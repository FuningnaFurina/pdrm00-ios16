/*
 * rectest: what the iOS side of the microphone does, step by step, and what it says about it.
 *
 * A launchd job (root) that runs once at boot. Everything is written to stdout (launchd) and to
 * /dev/console (the serial console and the kernel's ring; the same words as the kernel's "sweet mic:" lines).
 *
 *   1. looks at what the privacy daemon (tccd) keeps in /private/var/mobile/Library/TCC;
 *   2. opens /dev/hakios-mic itself and reads a second of PCM -- the kernel's microphone path, without
 *      iOS or the HAL plug-in in the way; both 1 and 2 are looked at again at every tenth attempt;
 *   3. every ten seconds, in a child process (so a crash there is reported and the loop goes on):
 *        AVAudioSession: category, recordPermission, isInputAvailable, availableInputs, currentRoute,
 *        setCategory:PlayAndRecord, setActive:YES, then AVAudioRecorder for three seconds into /tmp/rectest.wav,
 *        its meters every half second, then the file read back (peak / RMS / each tenth of a second).
 *
 * Built by .github/workflows/hal.yml with xcrun --sdk iphoneos clang. Runtime-only ObjC like HakiOS's
 * record_test.c (the frameworks dlopen'd at run time, no AVFAudio link-time), so a missing framework is
 * said rather than a load failure.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define WAV_PATH "/tmp/rectest.wav"

static int console_fd = -1;
static struct timespec started;
static const char *avfaudio_path;

static double
since(const struct timespec *from)
{
	struct timespec now;

	clock_gettime(CLOCK_MONOTONIC, &now);
	return (double)(now.tv_sec - from->tv_sec) + (double)(now.tv_nsec - from->tv_nsec) / 1e9;
}

static void
rlog(const char *format, ...)
{
	char body[768], line[832];
	va_list ap;
	int n;

	va_start(ap, format);
	n = vsnprintf(body, sizeof(body), format, ap);
	va_end(ap);
	if (n < 0) {
		return;
	}
	if (n > (int)sizeof(body) - 1) {
		n = (int)sizeof(body) - 1;
	}
	n = snprintf(line, sizeof(line), "rectest [%7.2f s]: %.*s\n", since(&started), n, body);
	if (n <= 0) {
		return;
	}
	if (n > (int)sizeof(line) - 1) {
		n = (int)sizeof(line) - 1;
	}
	(void)write(1, line, (size_t)n);
	if (console_fd >= 0) {
		(void)write(console_fd, line, (size_t)n);
	}
}

static SEL
sel(const char *name)
{
	return sel_registerName(name);
}

static id
send(id object, const char *selector)
{
	return object ? ((id (*)(id, SEL))objc_msgSend)(object, sel_registerName(selector)) : NULL;
}

static const char *
text(id object)
{
	id description = object ? send(object, "description") : NULL;
	const char *utf8 = description ? ((const char *(*)(id, SEL))objc_msgSend)(description, sel_registerName("UTF8String")) : NULL;

	return utf8 ? utf8 : "(none)";
}

static unsigned long
count_of(id array)
{
	return array ? ((unsigned long (*)(id, SEL))objc_msgSend)(array, sel_registerName("count")) : 0;
}

static id
item(id array, unsigned long i)
{
	return array ? ((id (*)(id, SEL, unsigned long))objc_msgSend)(array, sel_registerName("objectAtIndex:"), i) : NULL;
}

static id
constant(const char *framework_path, const char *name)
{
	void *framework = framework_path ? dlopen(framework_path, RTLD_NOW | RTLD_GLOBAL) : NULL;
	id *value = framework ? dlsym(framework, name) : NULL;

	return value ? *value : NULL;
}

static void
ports(const char *what, id list)
{
	unsigned long n = count_of(list), i;

	rlog("  %s: %lu", what, n);
	for (i = 0; i < n; i++) {
		id port = item(list, i);

		rlog("    \"%s\" %s (%s)", text(send(port, "portName")), text(send(port, "portType")), text(send(port, "UID")));
	}
}

/* ---- what tccd has on disk ------------------------------------------------------------------------------- */

static void
tcc_look(void)
{
	static const char *paths[] = {
		"/private/var/mobile/Library",
		"/private/var/mobile/Library/TCC",
		"/private/var/mobile/Library/TCC/TCC.db",
		"/private/var/mobile/Library/TCC/TCC.db-wal",
		"/private/var/mobile/Library/TCC/TCC.db-shm",
	};
	struct stat st;
	unsigned i;

	for (i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
		if (stat(paths[i], &st) == 0) {
			rlog("tcc: %s: mode %o owner %u:%u size %lld", paths[i], (unsigned)(st.st_mode & 07777), (unsigned)st.st_uid,
			    (unsigned)st.st_gid, (long long)st.st_size);
		} else {
			rlog("tcc: %s: %s", paths[i], strerror(errno));
		}
	}
	{
		DIR *dir = opendir("/private/var/mobile/Library/TCC");
		struct dirent *e;
		int n = 0;

		if (dir == NULL) {
			return;
		}
		while ((e = readdir(dir)) != NULL && n < 16) {
			rlog("tcc dir: %s", e->d_name);
			n++;
		}
		closedir(dir);
	}
}

/* ---- the kernel's microphone, read directly -------------------------------------------------------------- */

static void
mic_probe_kernel(void)
{
	int fd = open("/dev/hakios-mic", O_RDONLY | O_NONBLOCK);
	unsigned char buf[3840];
	struct timespec began;
	uint64_t frames = 0, peak = 0, zeros = 0;
	double sum = 0;
	int reads = 0, first_ms = -1;

	if (fd < 0) {
		rlog("mic: open /dev/hakios-mic: %s", strerror(errno));
		return;
	}
	rlog("mic: /dev/hakios-mic open (fd %d)", fd);
	clock_gettime(CLOCK_MONOTONIC, &began);
	for (;;) {
		ssize_t got = read(fd, buf, sizeof(buf));

		if (got > 0) {
			int i;

			if (first_ms < 0) {
				first_ms = (int)(since(&began) * 1000);
				rlog("mic: first data after %d ms (%ld bytes)", first_ms, (long)got);
			}
			reads++;
			for (i = 0; i + 1 < got; i += 2) {
				int16_t v = (int16_t)(buf[i] | (buf[i + 1] << 8));
				double a = v < 0 ? -(double)v : (double)v;

				frames++;
				sum += (double)v * v;
				if ((uint64_t)a > peak) {
					peak = (uint64_t)a;
				}
				if (v == 0) {
					zeros++;
				}
			}
			if (frames >= 48000) {
				break;
			}
		} else if (got < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
			rlog("mic: read: %s", strerror(errno));
			break;
		}
		if (since(&began) > 5.0) {
			break;
		}
		usleep(10000);
	}
	close(fd);
	if (frames == 0) {
		rlog("mic: /dev/hakios-mic: no data in 5 s");
	} else {
		double rms = sqrt(sum / (double)frames);

		rlog("mic: /dev/hakios-mic: %llu frames in %d reads, %llu zeros, rms %.1f of 32768 (%.1f dBFS), peak %llu, first data %d ms",
		    (unsigned long long)frames, reads, (unsigned long long)zeros, rms, 20.0 * log10(rms / 32768.0 + 1e-12),
		    (unsigned long long)peak, first_ms);
	}
}

/* ---- the iOS side: AVAudioSession and AVAudioRecorder -------------------------------------------------- */

static bool
load_audio_frameworks(void)
{
	static const char *paths[] = {
		"/System/Library/Frameworks/AVFAudio.framework/AVFAudio",
		"/System/Library/Frameworks/AVFoundation.framework/Frameworks/AVFAudio.framework/AVFAudio",
		"/System/Library/PrivateFrameworks/AVFAudio.framework/AVFAudio",
	};
	static bool tried, loaded;
	unsigned i;

	if (tried) {
		return loaded;
	}
	tried = true;
	for (i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
		if (dlopen(paths[i], RTLD_NOW | RTLD_GLOBAL) != NULL) {
			loaded = true;
			avfaudio_path = paths[i];
			break;
		}
	}
	if (loaded) {
		rlog("avfaudio: loaded %s", avfaudio_path);
	} else {
		const char *why = dlerror();

		rlog("avfaudio: dlopen: %s", why ? why : "?");
		return false;
	}
	if (dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW | RTLD_GLOBAL) == NULL) {
		rlog("avfaudio: (AVFoundation not loaded: %s)", dlerror());
	}
	return loaded;
}

static void
analyse(const char *path)
{
	FILE *file = fopen(path, "rb");
	unsigned char head[12], chunk[8];
	int16_t *samples = NULL;
	long count = 0, peak = 0, i;
	double sum = 0;

	if (file == NULL) {
		rlog("wav: %s: %s", path, strerror(errno));
		return;
	}
	if (fread(head, 1, 12, file) != 12 || memcmp(head, "RIFF", 4) != 0) {
		rlog("wav: %s: not a RIFF file", path);
		fclose(file);
		return;
	}
	while (fread(chunk, 1, 8, file) == 8) {
		uint32_t size = chunk[4] | chunk[5] << 8 | chunk[6] << 16 | (uint32_t)chunk[7] << 24;

		if (memcmp(chunk, "data", 4) == 0) {
			samples = (int16_t *)malloc(size + 2);
			if (samples == NULL) {
				break;
			}
			count = (long)fread(samples, 1, size, file) / 2;
			break;
		}
		fseek(file, (long)(size + (size & 1)), SEEK_CUR);
	}
	fclose(file);
	if (samples == NULL || count == 0) {
		rlog("wav: %s: no samples", path);
		free(samples);
		return;
	}
	for (i = 0; i < count; i++) {
		long v = samples[i] < 0 ? -(long)samples[i] : samples[i];

		if (v > peak) {
			peak = v;
		}
		sum += (double)samples[i] * samples[i];
	}
	rlog("wav: %s: %ld samples (%.2f s at 48000), peak %ld of 32768, rms %.1f dBFS", path, count, count / 48000.0, peak,
	    10.0 * log10(sum / count / (32768.0 * 32768.0) + 1e-20));
	{
		char line[640];
		long from;
		int n = 0;

		line[0] = 0;
		for (from = 0; from + 4800 <= count && n < 400; from += 4800) {
			double s = 0;
			long j;

			for (j = from; j < from + 4800; j++) {
				s += (double)samples[j] * samples[j];
			}
			n += snprintf(line + n, sizeof(line) - (size_t)n, " %.0f", 10.0 * log10(s / 4800 / (32768.0 * 32768.0) + 1e-20));
		}
		rlog("wav: dBFS each 0.1 s:%s", line);
	}
	free(samples);
}

static bool
record_attempt(int number)
{
	id session, error = NULL, category;
	BOOL ok;
	unsigned long permission;

	if (!load_audio_frameworks()) {
		return false;
	}
	session = send((id)objc_getClass("AVAudioSession"), "sharedInstance");
	if (session == NULL) {
		rlog("attempt %d: no AVAudioSession class or instance", number);
		return false;
	}
	rlog("attempt %d: category %s", number, text(send(session, "category")));
	if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("recordPermission"))) {
		permission = ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("recordPermission"));
		rlog("attempt %d: recordPermission '%c%c%c%c'", number, (int)(permission >> 24 & 0xff), (int)(permission >> 16 & 0xff),
		    (int)(permission >> 8 & 0xff), (int)(permission & 0xff));
	}
	rlog("attempt %d: input available: %s", number, ((BOOL (*)(id, SEL))objc_msgSend)(session, sel("isInputAvailable")) ? "yes" : "NO");
	ports("available inputs", send(session, "availableInputs"));
	ports("the route's inputs", send(send(session, "currentRoute"), "inputs"));

	category = constant(avfaudio_path, "AVAudioSessionCategoryPlayAndRecord");
	error = NULL;
	ok = ((BOOL (*)(id, SEL, id, id *))objc_msgSend)(session, sel("setCategory:error:"), category, &error);
	rlog("attempt %d: setCategory PlayAndRecord: %s%s", number, ok ? "ok" : "FAILED: ", ok ? "" : text(error));
	if (!ok) {
		return false;
	}
	if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("setAllowHapticsAndSystemSoundsDuringRecording:error:"))) {
		error = NULL;
		ok = ((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setAllowHapticsAndSystemSoundsDuringRecording:error:"), YES, &error);
		rlog("attempt %d: haptics while recording: %s%s", number, ok ? "ok" : "FAILED: ", ok ? "" : text(error));
	}
	error = NULL;
	ok = ((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), YES, &error);
	rlog("attempt %d: setActive YES: %s%s", number, ok ? "ok" : "FAILED: ", ok ? "" : text(error));
	if (!ok) {
		return false;
	}
	rlog("attempt %d: after setActive: input available: %s", number,
	    ((BOOL (*)(id, SEL))objc_msgSend)(session, sel("isInputAvailable")) ? "yes" : "NO");
	ports("available inputs after setActive", send(session, "availableInputs"));
	ports("the route's inputs after setActive", send(send(session, "currentRoute"), "inputs"));

	{
		typedef id (*InitURL)(id, SEL, id, id, id *);
		typedef void (*SetMeter)(id, SEL, BOOL);
		typedef BOOL (*Prepare)(id, SEL);
		typedef BOOL (*RecordFor)(id, SEL, double);
		typedef BOOL (*IsRecording)(id, SEL);
		typedef float (*PowerFor)(id, SEL, unsigned long);
		id recorder, url, settings;
		const void *keys[6], *values[6];
		CFNumberRef numbers[4];
		int vfmt = 'lpcm', vrate = 48000, vchan = 1, vbits = 16;
		int tenths;
		bool started = false;

		unlink(WAV_PATH);
		numbers[0] = CFNumberCreate(NULL, kCFNumberIntType, &vfmt);
		numbers[1] = CFNumberCreate(NULL, kCFNumberIntType, &vrate);
		numbers[2] = CFNumberCreate(NULL, kCFNumberIntType, &vchan);
		numbers[3] = CFNumberCreate(NULL, kCFNumberIntType, &vbits);
		keys[0] = CFSTR("AVFormatIDKey");
		values[0] = numbers[0];
		keys[1] = CFSTR("AVSampleRateKey");
		values[1] = numbers[1];
		keys[2] = CFSTR("AVNumberOfChannelsKey");
		values[2] = numbers[2];
		keys[3] = CFSTR("AVLinearPCMBitDepthKey");
		values[3] = numbers[3];
		keys[4] = CFSTR("AVLinearPCMIsFloatKey");
		values[4] = kCFBooleanFalse;
		keys[5] = CFSTR("AVLinearPCMIsBigEndianKey");
		values[5] = kCFBooleanFalse;
		settings = CFDictionaryCreate(NULL, keys, values, 6, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)WAV_PATH, (CFIndex)strlen(WAV_PATH), false);
		error = NULL;
		recorder = ((InitURL)objc_msgSend)(send((id)objc_getClass("AVAudioRecorder"), "alloc"), sel("initWithURL:settings:error:"),
		    (id)url, (id)settings, &error);
		if (recorder == NULL) {
			rlog("attempt %d: no AVAudioRecorder: %s", number, text(error));
			return false;
		}
		((SetMeter)objc_msgSend)(recorder, sel("setMeteringEnabled:"), YES);
		ok = ((Prepare)objc_msgSend)(recorder, sel("prepareToRecord"));
		rlog("attempt %d: prepareToRecord: %s", number, ok ? "ok" : "FAILED");
		ok = ((RecordFor)objc_msgSend)(recorder, sel("recordForDuration:"), 3.0);
		rlog("attempt %d: recordForDuration 3.0: %s", number, ok ? "ok" : "FAILED");
		if (!ok) {
			return false;
		}
		for (tenths = 0; tenths < 40; tenths++) {
			usleep(100000);
			((void (*)(id, SEL))objc_msgSend)(recorder, sel("updateMeters"));
			if (!((IsRecording)objc_msgSend)(recorder, sel("isRecording"))) {
				break;
			}
			if (tenths % 5 == 4) {
				float avg = ((PowerFor)objc_msgSend)(recorder, sel("averagePowerForChannel:"), 0);
				float peak = ((PowerFor)objc_msgSend)(recorder, sel("peakPowerForChannel:"), 0);

				rlog("attempt %d: meter at %.1f s: average %.1f dB, peak %.1f dB", number, (tenths + 1) * 0.1, avg, peak);
				started = true;
			}
		}
		rlog("attempt %d: isRecording now: %s", number, ((IsRecording)objc_msgSend)(recorder, sel("isRecording")) ? "yes" : "no");
		((void (*)(id, SEL))objc_msgSend)(recorder, sel("stop"));
		usleep(200000);
		if (started) {
			analyse(WAV_PATH);
		}
		((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), NO, (id *)0);
		return started;
	}
}

int
main(int argc, char **argv)
{
	int attempts = argc > 1 ? atoi(argv[1]) : 90;
	int i;

	(void)signal(SIGPIPE, SIG_IGN);
	console_fd = open("/dev/console", O_WRONLY | O_NOCTTY | O_NONBLOCK);
	clock_gettime(CLOCK_MONOTONIC, &started);
	rlog("start (pid %d, uid %u, gid %u, up to %d attempts)", getpid(), (unsigned)getuid(), (unsigned)getgid(), attempts);
	for (i = 1; i <= attempts; i++) {
		pid_t child;
		int status = 0;

		sleep(8);
		if (i == 1 || i % 10 == 1) {
			tcc_look();
			mic_probe_kernel();
		}
		child = fork();
		if (child == 0) {
			_exit(record_attempt(i) ? 0 : 1);
		}
		if (child < 0) {
			rlog("attempt %d: fork: %s", i, strerror(errno));
			sleep(2);
			continue;
		}
		if (waitpid(child, &status, 0) < 0) {
			rlog("attempt %d: waitpid: %s", i, strerror(errno));
			sleep(2);
			continue;
		}
		if (WIFSIGNALED(status)) {
			rlog("attempt %d: the child DIED by signal %d", i, WTERMSIG(status));
		} else if (WIFEXITED(status)) {
			rlog("attempt %d: child exit %d", i, WEXITSTATUS(status));
			if (WEXITSTATUS(status) == 0) {
				rlog("attempt %d: recording worked; done", i);
				break;
			}
		}
		sleep(2);
	}
	rlog("end");
	return 0;
}
