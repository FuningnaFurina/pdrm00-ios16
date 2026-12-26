/*
 * rectest: what the iOS side of the microphone does, step by step, and what it says about it.
 *
 * A launchd job (root) that runs once at boot. Everything is written to stdout (launchd) and to
 * /dev/console (the serial console and the kernel's ring; the same words as the kernel's "sweet mic:" lines).
 *
 *   1. looks at what the privacy daemon (tccd) keeps in /private/var/mobile/Library/TCC;
 *   2. asks the kernel (csops CS_OPS_ENTITLEMENTS_BLOB) what a few running processes -- VoiceMemos,
 *      SpringBoard, tccd, mediaserverd, backboardd, launchd and rectest itself -- carry as entitlements:
 *      whether the XML blob comes back at all and whether it has com.apple.private.tcc.allow and
 *      kTCCServiceMicrophone;
 *   3. opens /dev/hakios-mic itself and reads a second of PCM -- the kernel's microphone path, without
 *      iOS or the HAL plug-in in the way; 1, 2 and 3 are looked at again at every tenth attempt;
 *   4. every ten seconds, in a child process (so a crash there is reported and the loop goes on):
 *        AVAudioSession: category, recordPermission, isInputAvailable, availableInputs, currentRoute,
 *        setCategory:PlayAndRecord, setActive:YES, then AVAudioRecorder for three seconds into /tmp/rectest.wav,
 *        its meters every half second, then the file read back (peak / RMS / each tenth of a second).
 *   usage: rectest_ent [attempts] [probe_delay_seconds] [mode]
 *   mode "engine": after the same session setup (setCategory PlayAndRecord, setActive YES), do not
 *        use AVAudioRecorder; start AVAudioEngine with an inputNode tap only and print the NSError
 *        if startAndReturnError: fails (the way VoiceMemos records, tested cold with nothing before it).
 *   mode "vmm": do exactly what VoiceMemos's VMAudioService -__activateAudioSessionOnQueue:recording:error:
 *        does (setCategory:mode:routeSharingPolicy:options:error: PlayAndRecord/Default/0/0xc, then
 *        setPrefersNoInterruptionsFromSystemAlerts:YES, setEligibleForBTSmartRoutingConsideration:NO,
 *        setActive:YES withOptions:0), print every NSError, then start the AVAudioEngine.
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
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define WAV_PATH "/tmp/rectest.wav"

static struct timespec started;
static const char *avfaudio_path;
static const char *prog_tag = "";
static const char *test_mode = "";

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
	n = snprintf(line, sizeof(line), "rectest%s [%7.2f s]: %.*s\n", prog_tag, since(&started), n, body);
	if (n <= 0) {
		return;
	}
	if (n > (int)sizeof(line) - 1) {
		n = (int)sizeof(line) - 1;
	}
	(void)write(1, line, (size_t)n);
	{
		/* Opened, written and closed for every line, the way the HAL plug-in says its
		 * lines: one descriptor held open across the first sleep stopped reaching the
		 * console after the first two lines. */
		int fd = open("/dev/console", O_WRONLY | O_NOCTTY | O_NONBLOCK);

		if (fd >= 0) {
			(void)write(fd, line, (size_t)n);
			close(fd);
		}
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

/* ---- the TCC database itself, and the system's own answer -------------------------------------------------- */

typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;

static int (*sqlite_open)(const char *, sqlite3 **, int, const char *);
static int (*sqlite_close)(sqlite3 *);
static int (*sqlite_prepare)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
static int (*sqlite_step)(sqlite3_stmt *);
static int (*sqlite_finalize)(sqlite3_stmt *);
static int (*sqlite_columns)(sqlite3_stmt *);
static const unsigned char *(*sqlite_cell)(sqlite3_stmt *, int);
static const char *(*sqlite_error)(sqlite3 *);

static void
db_query(sqlite3 *db, const char *what, const char *sql, int most)
{
	sqlite3_stmt *st = NULL;
	int rc, rows = 0;

	rc = sqlite_prepare(db, sql, -1, &st, NULL);
	if (rc != 0) {
		rlog("tcc db: %s: prepare rc %d (%s)", what, rc, sqlite_error(db));
		return;
	}
	while ((rc = sqlite_step(st)) == 100 /* SQLITE_ROW */ && rows < most) {
		int n = sqlite_columns(st), c, used = 0;
		char line[704];

		line[0] = 0;
		for (c = 0; c < n; c++) {
			const char *t = (const char *)sqlite_cell(st, c);

			if (used < (int)sizeof(line) - 80) {
				used += snprintf(line + used, sizeof(line) - (size_t)used, "%s%s", c > 0 ? " | " : "", t ? t : "(null)");
			}
		}
		rlog("tcc db: %s: %s", what, line);
		rows++;
	}
	if (rc != 101 /* SQLITE_DONE */) {
		rlog("tcc db: %s: step rc %d (%s)", what, rc, sqlite_error(db));
	}
	sqlite_finalize(st);
}

static void
tcc_db_look(void)
{
	static const char *names[] = { "TCC.db", "TCC.db-wal", "TCC.db-shm" };
	static const char *libs[] = { "/usr/lib/libsqlite3.dylib", "libsqlite3.dylib" };
	void *lib = NULL;
	sqlite3 *db = NULL;
	int i, rc;

	for (i = 0; i < 3; i++) {
		char from[256], to[256], buf[65536];
		int in, out;

		snprintf(from, sizeof(from), "/private/var/mobile/Library/TCC/%s", names[i]);
		snprintf(to, sizeof(to), "/tmp/tccdump.db%s", names[i] + 6);
		in = open(from, O_RDONLY);
		if (in < 0) {
			continue;
		}
		out = open(to, O_WRONLY | O_CREAT | O_TRUNC, 0600);
		if (out < 0) {
			rlog("tcc db: copy %s: %s", to, strerror(errno));
			close(in);
			continue;
		}
		{
			long long total = 0;
			ssize_t got;

			while ((got = read(in, buf, sizeof(buf))) > 0) {
				ssize_t put = 0;

				while (put < got) {
					ssize_t w = write(out, buf + put, (size_t)(got - put));

					if (w <= 0) {
						break;
					}
					put += w;
				}
				total += put;
			}
			rlog("tcc db: copied %s (%lld bytes)", names[i], total);
		}
		close(in);
		close(out);
	}
	for (i = 0; i < 2 && lib == NULL; i++) {
		lib = dlopen(libs[i], RTLD_NOW | RTLD_GLOBAL);
	}
	if (lib == NULL) {
		rlog("tcc db: no sqlite library: %s", dlerror());
		return;
	}
	*(void **)(&sqlite_open) = dlsym(lib, "sqlite3_open_v2");
	*(void **)(&sqlite_close) = dlsym(lib, "sqlite3_close");
	*(void **)(&sqlite_prepare) = dlsym(lib, "sqlite3_prepare_v2");
	*(void **)(&sqlite_step) = dlsym(lib, "sqlite3_step");
	*(void **)(&sqlite_finalize) = dlsym(lib, "sqlite3_finalize");
	*(void **)(&sqlite_columns) = dlsym(lib, "sqlite3_column_count");
	*(void **)(&sqlite_cell) = dlsym(lib, "sqlite3_column_text");
	*(void **)(&sqlite_error) = dlsym(lib, "sqlite3_errmsg");
	if (sqlite_open == NULL || sqlite_prepare == NULL || sqlite_step == NULL || sqlite_finalize == NULL ||
	    sqlite_columns == NULL || sqlite_cell == NULL || sqlite_error == NULL) {
		rlog("tcc db: the sqlite library has no functions we know");
		return;
	}
	rc = sqlite_open("/tmp/tccdump.db", &db, 1 /* SQLITE_OPEN_READONLY */, NULL);
	if (rc != 0 || db == NULL) {
		rlog("tcc db: open rc %d (%s)", rc, db ? sqlite_error(db) : "no handle");
		return;
	}
	db_query(db, "tables", "SELECT name FROM sqlite_master WHERE type = 'table'", 40);
	db_query(db, "admin", "SELECT key, value FROM admin", 40);
	db_query(db, "access",
	    "SELECT service, client, client_type, auth_value, auth_reason, auth_version, policy_id, flags FROM access", 200);
	db_query(db, "overrides", "SELECT * FROM access_overrides", 20);
	if (sqlite_close != NULL) {
		sqlite_close(db);
	}
}

static void
tcc_preflight_look(void)
{
	void *lib = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW);
	int (*preflight)(CFStringRef, CFDictionaryRef);
	CFStringRef service;
	int answer;

	if (lib == NULL) {
		rlog("tcc preflight: %s", dlerror());
		return;
	}
	*(void **)(&preflight) = dlsym(lib, "TCCAccessPreflight");
	if (preflight == NULL) {
		rlog("tcc preflight: no TCCAccessPreflight");
		return;
	}
	service = CFStringCreateWithCString(NULL, "kTCCServiceMicrophone", kCFStringEncodingUTF8);
	answer = preflight(service, NULL);
	rlog("tcc preflight kTCCServiceMicrophone: %d (0 granted, 1 denied, 2 unknown)", answer);
	CFRelease(service);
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

/* ---- what the kernel tells userland about entitlements (csops) ------------------------------------------ */

static int
csops_call(int pid, unsigned int ops, void *buffer, size_t size)
{
	static int looked;
	static void *cs, *raw;

	if (!looked) {
		looked = 1;
		cs = dlsym(RTLD_DEFAULT, "csops");
		if (cs == NULL) {
			cs = dlsym(RTLD_DEFAULT, "__csops");
		}
		if (cs == NULL) {
			raw = dlsym(RTLD_DEFAULT, "syscall");
		}
	}
	if (cs != NULL) {
		return ((int (*)(int, unsigned int, void *, size_t))cs)(pid, ops, buffer, size);
	}
	if (raw != NULL) {
		/* arm64 syscall 169 is csops (bsd/kern/syscalls.master). */
		return ((int (*)(int, int, int, void *, size_t))raw)(169, pid, (int)ops, buffer, size);
	}
	errno = ENOSYS;
	return -1;
}

static void
entitlements_of(const char *who, int pid)
{
	static unsigned char blob[32768];
	static const char key[] = "<key>com.apple.private.tcc.allow</key>";
	const char *xml, *allow, *mic;
	uint32_t magic, length;
	int r, e;
	size_t n;

	memset(blob, 0, sizeof(blob));
	errno = 0;
	/* 7 = CS_OPS_ENTITLEMENTS_BLOB: returns a CS_GenericBlob (magic, length big-endian, then the XML). */
	r = csops_call(pid, 7, blob, sizeof(blob) - 1);
	e = errno;
	if (r != 0) {
		rlog("ent: %s (pid %d): csops entitlements: ret %d errno %d (%s)", who, pid, r, e, strerror(e));
		return;
	}
	magic = ((uint32_t)blob[0] << 24) | ((uint32_t)blob[1] << 16) | ((uint32_t)blob[2] << 8) | blob[3];
	length = ((uint32_t)blob[4] << 24) | ((uint32_t)blob[5] << 16) | ((uint32_t)blob[6] << 8) | blob[7];
	if (magic != 0xfade7171u) { /* CSMAGIC_EMBEDDED_ENTITLEMENTS */
		rlog("ent: %s (pid %d): csops entitlements: ret 0 but magic 0x%08x length %u (no XML blob seen by csops)",
		    who, pid, magic, length);
		return;
	}
	blob[sizeof(blob) - 1] = 0;
	if (length < sizeof(blob)) {
		blob[length] = 0;
	}
	xml = (const char *)(blob + 8);
	allow = strstr(xml, key);
	mic = strstr(xml, "kTCCServiceMicrophone");
	rlog("ent: %s (pid %d): XML blob %u bytes; tcc.allow key %s; kTCCServiceMicrophone %s", who, pid, length,
	    allow ? "PRESENT" : "absent", mic ? "PRESENT" : "absent");
	if (allow != NULL) {
		char part[220];
		const char *p = allow + sizeof(key) - 1;

		n = 0;
		while (*p != 0 && n + 1 < sizeof(part) && n < 190) {
			char c = *p++;

			if (c == '\n' || c == '\r' || c == '\t') {
				c = ' ';
			}
			part[n++] = c;
		}
		part[n] = 0;
		rlog("ent: %s: tcc.allow =%s", who, part);
	}
}

static void
entitlements_look(void)
{
	int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
	size_t len = 0;
	struct kinfo_proc *list;
	unsigned i, n, asked = 0;

	if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len < sizeof(struct kinfo_proc)) {
		rlog("ent: sysctl KERN_PROC_ALL size: %s", strerror(errno));
		return;
	}
	len += sizeof(struct kinfo_proc) * 32;
	list = (struct kinfo_proc *)malloc(len);
	if (list == NULL) {
		rlog("ent: malloc %lu: %s", (unsigned long)len, strerror(errno));
		return;
	}
	if (sysctl(mib, 4, list, &len, NULL, 0) != 0) {
		rlog("ent: sysctl KERN_PROC_ALL: %s", strerror(errno));
		free(list);
		return;
	}
	n = (unsigned)(len / sizeof(struct kinfo_proc));
	for (i = 0; i < n; i++) {
		char name[24];
		unsigned j;

		for (j = 0; j + 1 < sizeof(name) && j < sizeof(list[i].kp_proc.p_comm) && list[i].kp_proc.p_comm[j] != 0; j++) {
			name[j] = list[i].kp_proc.p_comm[j];
		}
		name[j] = 0;
		if (name[0] == 0) {
			continue;
		}
		if (strstr(name, "VoiceMemos") != NULL || strcmp(name, "SpringBoard") == 0 || strcmp(name, "tccd") == 0 ||
		    strcmp(name, "mediaserverd") == 0 || strcmp(name, "backboardd") == 0 || strcmp(name, "launchd") == 0) {
			entitlements_of(name, list[i].kp_proc.p_pid);
			asked++;
		}
	}
	entitlements_of("rectest", getpid());
	rlog("ent: %u processes listed, %u asked (rectest pid %d too)", n, asked, (int)getpid());
	free(list);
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

/* ---- AVAudioEngine, the way VoiceMemos records (inputNode + installTapOnBus) ---------------------------- */

static volatile int eng_taps;
static volatile unsigned long eng_frames;

static bool
engine_attempt(int number)
{
	id engine, input, format, error = NULL;
	BOOL ok;
	double sr = 0;
	unsigned long ch = 0;

	engine = send(send((id)objc_getClass("AVAudioEngine"), "alloc"), "init");
	if (engine == NULL) {
		rlog("attempt %d: engine: no AVAudioEngine", number);
		return false;
	}
	input = send(engine, "inputNode");
	rlog("attempt %d: engine: inputNode %p", number, (void *)input);
	if (input == NULL) {
		return false;
	}
	format = ((id (*)(id, SEL, unsigned long))objc_msgSend)(input, sel("outputFormatForBus:"), 0UL);
	if (format == NULL) {
		format = ((id (*)(id, SEL, unsigned long))objc_msgSend)(input, sel("inputFormatForBus:"), 0UL);
	}
	if (format != NULL) {
		sr = ((double (*)(id, SEL))objc_msgSend)(format, sel("sampleRate"));
		ch = ((unsigned long (*)(id, SEL))objc_msgSend)(format, sel("channelCount"));
		rlog("attempt %d: engine: input format %.0f Hz, %lu ch (%s)", number, sr, ch, text(format));
	} else {
		rlog("attempt %d: engine: input format nil", number);
	}
	eng_taps = 0;
	eng_frames = 0;
	((void (*)(id, SEL, unsigned long, unsigned int, id, void (^)(id, id)))objc_msgSend)(input,
	    sel("installTapOnBus:bufferSize:format:block:"), 0UL, 4096U, (id)NULL, ^(id buffer, id when) {
		(void)when;
		eng_taps++;
		eng_frames += ((unsigned long (*)(id, SEL))objc_msgSend)(buffer, sel("frameLength"));
	});
	rlog("attempt %d: engine: tap installed on bus 0", number);
	((void (*)(id, SEL))objc_msgSend)(engine, sel("prepare"));
	error = NULL;
	ok = ((BOOL (*)(id, SEL, id *))objc_msgSend)(engine, sel("startAndReturnError:"), &error);
	if (ok) {
		rlog("attempt %d: engine: startAndReturnError: ok", number);
	} else {
		long code = error ? ((long (*)(id, SEL))objc_msgSend)(error, sel("code")) : 0;
		id domain = error ? send(error, "domain") : NULL;

		rlog("attempt %d: engine: startAndReturnError: FAILED: %s (domain %s, code %ld)", number, text(error), text(domain),
		    code);
	}
	if (!ok) {
		return false;
	}
	usleep(2500000);
	rlog("attempt %d: engine: after 2.5 s: taps %d, frames %lu, running %s", number, (int)eng_taps, (unsigned long)eng_frames,
	    ((BOOL (*)(id, SEL))objc_msgSend)(engine, sel("isRunning")) ? "yes" : "no");
	((void (*)(id, SEL))objc_msgSend)(engine, sel("stop"));
	return eng_taps > 0;
}

/* ---- the exact session activation VMAudioService -__activateAudioSessionOnQueue:recording:error: does ----- */

static void
error_log(const char *what, id error)
{
	if (error == NULL) {
		rlog("vmm: %s: (no NSError)", what);
		return;
	}
	{
		long code = ((long (*)(id, SEL))objc_msgSend)(error, sel("code"));
		id domain = send(error, "domain");
		id desc = send(error, "localizedDescription");
		id info = send(error, "userInfo");

		rlog("vmm: %s: %s (domain %s, code %ld)", what, text(desc), text(domain), code);
		rlog("vmm: %s userInfo: %s", what, text(info));
		rlog("vmm: %s description: %s", what, text(error));
	}
}

/* ---- what VoiceMemos uses to pick the file it records into ------------------------------------------------ */

static void
vm_probe(void)
{
	void *framework = dlopen("/System/Library/PrivateFrameworks/VoiceMemos.framework/VoiceMemos", RTLD_NOW | RTLD_GLOBAL);
	const char *why = framework ? NULL : dlerror();
	Class model, service;
	id now, url, manager, group_url;

	rlog("vmprobe: dlopen VoiceMemos.framework %p (%s)", framework, framework ? "ok" : (why ? why : "?"));
	model = objc_getClass("RCSavedRecordingsModel");
	rlog("vmprobe: RCSavedRecordingsModel %p", (void *)model);
	if (model) {
		SEL standard = sel("standardURLForRecordingWithCreationDate:");
		BOOL answers = ((BOOL (*)(id, SEL, SEL))objc_msgSend)((id)model, sel("respondsToSelector:"), standard);

		rlog("vmprobe: standardURLForRecordingWithCreationDate: responds %d", (int)answers);
		if (answers) {
			now = ((id (*)(id, SEL))objc_msgSend)((id)objc_getClass("NSDate"), sel("date"));
			url = ((id (*)(id, SEL, id))objc_msgSend)((id)model, standard, now);
			rlog("vmprobe: standardURL -> %p %s", (void *)url, url ? text(url) : "(nil)");
		}
	}
	service = objc_getClass("RCSSavedRecordingService");
	rlog("vmprobe: RCSSavedRecordingService %p", (void *)service);
	if (service) {
		id shared = ((id (*)(id, SEL))objc_msgSend)((id)service, sel("sharedService"));

		rlog("vmprobe: sharedService -> %p (%s)", (void *)shared, shared ? object_getClassName(shared) : "-");
	}
	manager = (id)objc_getClass("NSFileManager");
	manager = manager ? send(manager, "defaultManager") : NULL;
	if (manager) {
		SEL group = sel("containerURLForSecurityApplicationGroupIdentifier:");

		if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(manager, sel("respondsToSelector:"), group)) {
			id group_name = ((id (*)(id, SEL, const char *))objc_msgSend)((id)objc_getClass("NSString"),
			    sel("stringWithUTF8String:"), "group.com.apple.VoiceMemos.shared");

			group_url = ((id (*)(id, SEL, id))objc_msgSend)(manager, group, group_name);
			rlog("vmprobe: group container url -> %p %s", (void *)group_url, group_url ? text(group_url) : "(nil)");
		}
	}
	{
		static const char *dirs[] = {
			"/private/var/mobile/Containers/Data/Application",
			"/private/var/mobile/Containers/Shared/AppGroup",
		};
		unsigned i;

		for (i = 0; i < sizeof(dirs) / sizeof(dirs[0]); i++) {
			DIR *dir = opendir(dirs[i]);
			struct dirent *e;
			int n = 0;

			if (dir != NULL) {
				while ((e = readdir(dir)) != NULL) {
					if (e->d_name[0] != '.') {
						n++;
					}
				}
				closedir(dir);
			}
			rlog("vmprobe: %s entries %d", dirs[i], n);
		}
	}
}

static bool
vmm_attempt(int number)
{
	id session, error = NULL, category, mode;
	BOOL ok, engine_ok;

	if (number == 1) {
		vm_probe();
	}
	session = send((id)objc_getClass("AVAudioSession"), "sharedInstance");
	if (session == NULL) {
		rlog("vmm: no AVAudioSession");
		return false;
	}
	rlog("vmm: session class %s", object_getClassName(session));
	rlog("vmm: before: category %s, mode %s, routeSharingPolicy %lu, categoryOptions 0x%lx",
	    text(send(session, "category")), text(send(session, "mode")),
	    ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("routeSharingPolicy")),
	    ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("categoryOptions")));
	rlog("vmm: responds: setCategory:mode:routeSharingPolicy:options:error: %d, setPrefersNoInterruptionsFromSystemAlerts:error: %d, setEligibleForBTSmartRoutingConsideration:error: %d, setActive:withOptions:error: %d",
	    ((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("setCategory:mode:routeSharingPolicy:options:error:")),
	    ((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("setPrefersNoInterruptionsFromSystemAlerts:error:")),
	    ((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("setEligibleForBTSmartRoutingConsideration:error:")),
	    ((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("setActive:withOptions:error:")));
	category = constant(avfaudio_path, "AVAudioSessionCategoryPlayAndRecord");
	mode = constant(avfaudio_path, "AVAudioSessionModeDefault");
	if (category == NULL || mode == NULL) {
		rlog("vmm: constants missing: category %p mode %p", (void *)category, (void *)mode);
		return false;
	}
	error = NULL;
	ok = ((BOOL (*)(id, SEL, id, id, unsigned long, unsigned long, id *))objc_msgSend)(session,
	    sel("setCategory:mode:routeSharingPolicy:options:error:"), category, mode, 0UL, 0xcUL, &error);
	rlog("vmm: setCategory PlayAndRecord / mode Default / policy 0 / options 0xc: %s", ok ? "ok" : "FAILED");
	if (!ok) {
		static const unsigned long policies[] = { 0, 1 };
		static const unsigned long options[] = { 0, 0x4, 0x8, 0xc, 0x10000 };
		unsigned i, j;

		error_log("setCategory", error);
		for (i = 0; i < sizeof(policies) / sizeof(policies[0]); i++) {
			for (j = 0; j < sizeof(options) / sizeof(options[0]); j++) {
				error = NULL;
				ok = ((BOOL (*)(id, SEL, id, id, unsigned long, unsigned long, id *))objc_msgSend)(session,
				    sel("setCategory:mode:routeSharingPolicy:options:error:"), category, mode, policies[i], options[j], &error);
				rlog("vmm:   try policy %lu options 0x%lx: %s%s", policies[i], options[j], ok ? "ok" : "FAILED ",
				    ok ? "" : text(error));
			}
		}
		error = NULL;
		ok = ((BOOL (*)(id, SEL, id, id *))objc_msgSend)(session, sel("setCategory:error:"), category, &error);
		rlog("vmm:   try plain setCategory:error: PlayAndRecord: %s%s", ok ? "ok" : "FAILED ", ok ? "" : text(error));
		return false;
	}
	error = NULL;
	ok = ((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setPrefersNoInterruptionsFromSystemAlerts:error:"), YES, &error);
	rlog("vmm: setPrefersNoInterruptionsFromSystemAlerts YES: %s", ok ? "ok" : "FAILED");
	if (!ok) {
		error_log("setPrefersNoInterruptionsFromSystemAlerts", error);
	}
	error = NULL;
	ok = ((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setEligibleForBTSmartRoutingConsideration:error:"), NO, &error);
	rlog("vmm: setEligibleForBTSmartRoutingConsideration NO: %s", ok ? "ok" : "FAILED");
	if (!ok) {
		error_log("setEligibleForBTSmartRoutingConsideration", error);
	}
	error = NULL;
	ok = ((BOOL (*)(id, SEL, BOOL, unsigned long, id *))objc_msgSend)(session, sel("setActive:withOptions:error:"), YES, 0UL, &error);
	rlog("vmm: setActive YES withOptions 0: %s", ok ? "ok" : "FAILED");
	if (!ok) {
		error_log("setActive", error);
		return false;
	}
	rlog("vmm: after setActive: input available %s, category %s, mode %s, routeSharingPolicy %lu, categoryOptions 0x%lx",
	    ((BOOL (*)(id, SEL))objc_msgSend)(session, sel("isInputAvailable")) ? "yes" : "NO",
	    text(send(session, "category")), text(send(session, "mode")),
	    ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("routeSharingPolicy")),
	    ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("categoryOptions")));
	ports("available inputs", send(session, "availableInputs"));
	ports("the route's inputs", send(send(session, "currentRoute"), "inputs"));
	engine_ok = engine_attempt(number);
	rlog("vmm: engine test: %s", engine_ok ? "worked" : "did not work");
	((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), NO, (id *)0);
	return engine_ok;
}

/* ---- what voicememod's -[RCSSavedRecordingService openAudioFile:settings:metadata:error:] writes with ----------
 * VoiceMemos asks the daemon for an AAC .m4a; the daemon builds RCSAssetWriter (an RCAssetWriter, an AVAssetWriter
 * subclass) out of AVAudioFormat/AVAssetWriterInput and fails with NSURLErrorDomain -1100 under
 * NSOSStatusErrorDomain -17508.  This repeats the same constructions with the exact settings dictionary (including
 * the odd AVEncoderQualityKey) and logs NSError at every step, as root and as mobile (501), to find which call
 * returns -17508 and whether it is a credentials problem.  */

static void
avw_error(const char *what, id error)
{
	if (error == NULL) {
		rlog("avw: %s: (no NSError)", what);
		return;
	}
	{
		long code = ((long (*)(id, SEL))objc_msgSend)(error, sel("code"));
		id domain = send(error, "domain");
		id desc = send(error, "localizedDescription");

		rlog("avw: %s: %s (domain %s, code %ld)", what, text(desc), text(domain), code);
		rlog("avw: %s userInfo: %s", what, text(send(error, "userInfo")));
	}
}

static void
avw_stat(const char *what, const char *path)
{
	struct stat st;

	if (stat(path, &st) == 0) {
		rlog("avw: %s: %s: mode %o owner %u:%u size %lld", what, path, (unsigned)(st.st_mode & 07777), (unsigned)st.st_uid,
		    (unsigned)st.st_gid, (long long)st.st_size);
	} else {
		rlog("avw: %s: %s: %s", what, path, strerror(errno));
	}
}

static id
avw_settings(void)
{
	static const char *key_names[4] = {
		"AVFormatIDKey", "AVSampleRateKey", "AVNumberOfChannelsKey", "AVEncoderQualityKey",
	};
	int numbers[4];
	CFNumberRef values[4];
	const void *keys[4];
	int i;
	id settings;

	numbers[0] = 1633772320;	/* 'aac ' */
	numbers[1] = 48000;
	numbers[2] = 1;
	numbers[3] = 96;
	for (i = 0; i < 4; i++) {
		keys[i] = CFSTR("?");
		values[i] = CFNumberCreate(NULL, kCFNumberIntType, &numbers[i]);
	}
	keys[0] = CFSTR("AVFormatIDKey");
	keys[1] = CFSTR("AVSampleRateKey");
	keys[2] = CFSTR("AVNumberOfChannelsKey");
	keys[3] = CFSTR("AVEncoderQualityKey");
	(void)key_names;
	settings = (id)CFDictionaryCreate(NULL, keys, (const void **)values, 4, &kCFTypeDictionaryKeyCallBacks,
	    &kCFTypeDictionaryValueCallBacks);
	for (i = 0; i < 4; i++) {
		CFRelease(values[i]);
	}
	return settings;
}

static id
avw_url(const char *path)
{
	return (id)CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
}

static void
avw_try_audiofile(const char *who, id settings, const char *path)
{
	Class cls = objc_getClass("AVAudioFile");
	id url, file, error = NULL;

	unlink(path);
	url = avw_url(path);
	if (cls == NULL || url == NULL) {
		rlog("avw: [%s] AVAudioFile class %p url %p", who, (void *)cls, (void *)url);
		return;
	}
	file = ((id (*)(id, SEL, id, id, id *))objc_msgSend)(send((id)cls, "alloc"), sel("initForWriting:settings:error:"), url,
	    settings, &error);
	if (file == NULL) {
		avw_error("AVAudioFile initForWriting", error);
	} else {
		rlog("avw: [%s] AVAudioFile initForWriting: ok %s (fileFormat %s, processingFormat %s)", who, text(file),
		    text(send(file, "fileFormat")), text(send(file, "processingFormat")));
		{
			Class pcm_cls = objc_getClass("AVAudioPCMBuffer");

			if (pcm_cls != NULL) {
				id buffer = ((id (*)(id, SEL, id, unsigned long))objc_msgSend)(send((id)pcm_cls, "alloc"),
				    sel("initWithPCMFormat:frameCapacity:"), send(file, "processingFormat"), 4800UL);

				if (buffer != NULL) {
					id werror = NULL;
					BOOL wrote;

					((void (*)(id, SEL, unsigned long))objc_msgSend)(buffer, sel("setFrameLength:"), 4800UL);
					wrote = ((BOOL (*)(id, SEL, id, id *))objc_msgSend)(file, sel("writeFromBuffer:error:"),
					    buffer, &werror);
					rlog("avw: [%s] AVAudioFile writeFromBuffer: -> %d", who, (int)wrote);
					if (!wrote || werror != NULL) {
						avw_error("AVAudioFile writeFromBuffer", werror);
					}
				}
			}
		}
		if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(file, sel("respondsToSelector:"), sel("close"))) {
			((void (*)(id, SEL))objc_msgSend)(file, sel("close"));
		}
		avw_stat(who, path);
	}
}

static void
avw_try_writer(const char *who, id settings, const char *path, int precreate)
{
	typedef struct {
		long long value;
		int timescale;
		unsigned int flags;
		long long epoch;
	} rectime;
	static volatile int finish_done;
	Class writer_cls = objc_getClass("AVAssetWriter");
	Class format_cls = objc_getClass("AVAudioFormat");
	Class input_cls = objc_getClass("AVAssetWriterInput");
	rectime half_second = {2, 1, 1, 0}, zero = {0, 1, 1, 0};
	id url, writer = NULL, format = NULL, hint = NULL, input = NULL, error = NULL;
	BOOL ok, have_input = false;
	int waited;

	unlink(path);
	if (precreate) {
		int fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0644);

		if (fd >= 0) {
			close(fd);
		}
		rlog("avw: [%s] precreate %s -> fd %d %s", who, path, fd, fd < 0 ? strerror(errno) : "");
	}
	url = avw_url(path);
	rlog("avw: [%s] writer classes %p %p %p url %p", who, (void *)writer_cls, (void *)format_cls, (void *)input_cls,
	    (void *)url);
	if (writer_cls == NULL || url == NULL) {
		return;
	}
	writer = ((id (*)(id, SEL, id, id, id *))objc_msgSend)(send((id)writer_cls, "alloc"), sel("initWithURL:fileType:error:"),
	    url, (id)CFSTR("com.apple.m4a-audio"), &error);
	if (writer == NULL) {
		avw_error("AVAssetWriter init", error);
		return;
	}
	rlog("avw: [%s] AVAssetWriter init: ok %s", who, text(writer));
	avw_stat(who, path);
	format = ((id (*)(id, SEL, id))objc_msgSend)(send((id)format_cls, "alloc"), sel("initWithSettings:"), settings);
	if (format == NULL) {
		format = ((id (*)(id, SEL, unsigned long, double, unsigned long, BOOL))objc_msgSend)(
		    send((id)format_cls, "alloc"), sel("initWithCommonFormat:sampleRate:channels:interleaved:"), 1UL, 48000.0, 1UL,
		    YES);
		rlog("avw: [%s] initWithSettings: nil; initWithCommonFormat Float32 -> %p", who, (void *)format);
	} else {
		rlog("avw: [%s] AVAudioFormat initWithSettings: ok %s", who, text(format));
	}
	if (format != NULL) {
		// RCAssetWriter: fileFormat = initWithSettings:; processingFormat =
		// initWithCommonFormat:Float32 sampleRate:fileFormat.sampleRate
		// channels:fileFormat.channelCount interleaved:NO; sourceFormatHint is
		// processingFormat.formatDescription (LPCM), NOT fileFormat's.
		double sr = ((double (*)(id, SEL))objc_msgSend)(format, sel("sampleRate"));
		unsigned long ch = ((unsigned long (*)(id, SEL))objc_msgSend)(format, sel("channelCount"));
		id proc = ((id (*)(id, SEL, unsigned long, double, unsigned long, BOOL))objc_msgSend)(
		    send((id)format_cls, "alloc"), sel("initWithCommonFormat:sampleRate:channels:interleaved:"), 1UL, sr, ch,
		    NO);

		if (proc != NULL) {
			hint = ((id (*)(id, SEL))objc_msgSend)(proc, sel("formatDescription"));
			rlog("avw: [%s] processingFormat Float32 sr=%.0f ch=%lu %s -> formatDescription %p", who, sr, ch,
			    text(proc), (void *)hint);
		} else {
			hint = ((id (*)(id, SEL))objc_msgSend)(format, sel("formatDescription"));
			rlog("avw: [%s] processingFormat nil; fallback formatDescription %p", who, (void *)hint);
		}
	}
	input = ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)input_cls,
	    sel("assetWriterInputWithMediaType:outputSettings:sourceFormatHint:"), (id)CFSTR("soun"), settings, hint);
	rlog("avw: [%s] AVAssetWriterInput assetWriterInputWithMediaType:soun outputSettings:settings sourceFormatHint: -> %p",
	    who, (void *)input);
	if (input == NULL) {
		input = ((id (*)(id, SEL, id, id))objc_msgSend)((id)input_cls,
		    sel("assetWriterInputWithMediaType:outputSettings:"), (id)CFSTR("soun"), settings);
		rlog("avw: [%s] AVAssetWriterInput (no hint) -> %p", who, (void *)input);
	}
	if (input != NULL) {
		((void (*)(id, SEL, BOOL))objc_msgSend)(input, sel("setExpectsMediaDataInRealTime:"), YES);
		ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(writer, sel("canAddInput:"), input);
		rlog("avw: [%s] canAddInput: %d", who, (int)ok);
		if (ok) {
			((void (*)(id, SEL, id))objc_msgSend)(writer, sel("addInput:"), input);
			have_input = true;
		}
	}
	((void (*)(id, SEL, rectime))objc_msgSend)(writer, sel("setMovieFragmentInterval:"), half_second);
	if (have_input) {
		ok = ((BOOL (*)(id, SEL))objc_msgSend)(writer, sel("startWriting"));
		rlog("avw: [%s] startWriting -> %d", who, (int)ok);
		if (ok) {
			((void (*)(id, SEL, rectime))objc_msgSend)(writer, sel("startSessionAtSourceTime:"), zero);
			finish_done = 0;
			((void (*)(id, SEL, void (^)(void)))objc_msgSend)(writer, sel("finishWritingWithCompletionHandler:"), ^{
				finish_done = 1;
			});
			for (waited = 0; waited < 50 && !finish_done; waited++) {
				usleep(100000);
			}
			rlog("avw: [%s] finishWritingWithCompletionHandler: answered %d", who, (int)finish_done);
		}
	}
	{
		long status = ((long (*)(id, SEL))objc_msgSend)(writer, sel("status"));

		rlog("avw: [%s] writer status %ld (%s)", who, status,
		    status == 1 ? "writing" : status == 2 ? "completed" : status == 3 ? "failed" : status == 4 ? "cancelled" :
		    "unknown");
	}
	error = send(writer, "error");
	avw_error("writer error", error);
	avw_stat(who, path);
}

static void
avw_try_recorder_aac(const char *who, id settings, const char *path)
{
	Class cls = objc_getClass("AVAudioRecorder");
	Class sess_cls = objc_getClass("AVAudioSession");
	id session = NULL, url, recorder, error = NULL, category;
	BOOL ok;

	unlink(path);
	url = avw_url(path);
	if (cls == NULL || url == NULL) {
		return;
	}
	if (sess_cls != NULL) {
		session = send((id)sess_cls, "sharedInstance");
	}
	if (session != NULL) {
		category = constant(avfaudio_path, "AVAudioSessionCategoryPlayAndRecord");
		error = NULL;
		ok = ((BOOL (*)(id, SEL, id, id *))objc_msgSend)(session, sel("setCategory:error:"), category, &error);
		rlog("avw: [%s] session setCategory: %d%s%s", who, (int)ok, ok ? "" : " ", ok ? "" : text(error));
		error = NULL;
		ok = ((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), YES, &error);
		rlog("avw: [%s] session setActive: %d%s%s", who, (int)ok, ok ? "" : " ", ok ? "" : text(error));
	}
	recorder = ((id (*)(id, SEL, id, id, id *))objc_msgSend)(send((id)cls, "alloc"), sel("initWithURL:settings:error:"), url,
	    settings, &error);
	if (recorder == NULL) {
		avw_error("AVAudioRecorder initWithURL", error);
	} else {
		ok = ((BOOL (*)(id, SEL))objc_msgSend)(recorder, sel("prepareToRecord"));
		rlog("avw: [%s] recorder prepareToRecord: %d", who, (int)ok);
		ok = ((BOOL (*)(id, SEL, double))objc_msgSend)(recorder, sel("recordForDuration:"), 1.0);
		rlog("avw: [%s] recorder recordForDuration 1.0: %d", who, (int)ok);
		if (ok) {
			usleep(1500000);
			rlog("avw: [%s] recorder isRecording: %d", who,
			    (int)((BOOL (*)(id, SEL))objc_msgSend)(recorder, sel("isRecording")));
			((void (*)(id, SEL))objc_msgSend)(recorder, sel("stop"));
			usleep(200000);
			avw_stat(who, path);
		}
	}
	if (session != NULL) {
		((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), NO, (id *)0);
	}
}

static void
avw_pass(const char *who)
{
	id settings = avw_settings();
	char file_path[256], writer_path[256], writer2_path[256], rec_path[256];

	snprintf(file_path, sizeof(file_path), "/private/var/mobile/Library/Recordings/avw-%s-file.m4a", who);
	snprintf(writer_path, sizeof(writer_path), "/private/var/mobile/Library/Recordings/avw-%s-writer.m4a", who);
	snprintf(writer2_path, sizeof(writer2_path), "/private/var/mobile/Library/Recordings/avw-%s-writer2.m4a", who);
	snprintf(rec_path, sizeof(rec_path), "/private/var/mobile/Library/Recordings/avw-%s-rec.m4a", who);
	rlog("avw: === [%s] uid %u gid %u settings %s", who, (unsigned)getuid(), (unsigned)getgid(), text(settings));
	avw_stat(who, "/private/var/mobile/Library/Recordings");
	avw_stat(who, "/private/var/mobile/Containers/Data/Application/77BFAD89-6C78-4531-9250-57494D9A9C49/Library/Recordings");
	avw_stat(who, "/private/var/mobile/Containers/Shared/AppGroup/01C9595C-00E3-4E99-A810-82FAA1F8C998/Library/Recordings");
	avw_try_audiofile(who, settings, file_path);
	avw_try_writer(who, settings, writer_path, 0);
	avw_try_writer(who, settings, writer2_path, 1);
	avw_try_recorder_aac(who, settings, rec_path);
	CFRelease(settings);
}

static bool
avw_attempt(int number)
{
	struct stat st;

	rlog("avw: attempt %d", number);
	if (number == 1) {
		vm_probe();
	}
	avw_pass("root");
	if (stat("/dev/console", &st) == 0) {
		rlog("avw: /dev/console mode %o owner %u:%u", (unsigned)(st.st_mode & 07777), (unsigned)st.st_uid, (unsigned)st.st_gid);
	}
	if (chmod("/dev/console", 0666) != 0) {
		rlog("avw: chmod /dev/console: %s", strerror(errno));
	}
	if (setgid(501) != 0 || setuid(501) != 0) {
		rlog("avw: setuid(501): %s", strerror(errno));
	}
	avw_pass("mobile");
	return false;
}

static bool
record_attempt(int number)
{
	id session, error = NULL, category;
	BOOL ok;
	unsigned long permission;

	/* TCC.framework is ObjC: load it and call it in the forked child only.  The parent must stay
	   ObjC-free, or fork() trips the ObjC fork-safety check (root10: child died with SIGABRT). */
	tcc_preflight_look();
	if (!load_audio_frameworks()) {
		return false;
	}
	if (strcmp(test_mode, "vmm") == 0) {
		return vmm_attempt(number);
	}
	if (strcmp(test_mode, "avw") == 0) {
		return avw_attempt(number);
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
	if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("requestRecordPermission:"))) {
		rlog("attempt %d: asking the system (requestRecordPermission)", number);
		((void (*)(id, SEL, void (^)(BOOL)))objc_msgSend)(session, sel("requestRecordPermission:"), ^(BOOL granted) {
			rlog("attempt %d: requestRecordPermission answered granted=%d", number, (int)granted);
		});
		usleep(1500000);
		if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(session, sel("respondsToSelector:"), sel("recordPermission"))) {
			permission = ((unsigned long (*)(id, SEL))objc_msgSend)(session, sel("recordPermission"));
			rlog("attempt %d: recordPermission after asking '%c%c%c%c'", number, (int)(permission >> 24 & 0xff),
			    (int)(permission >> 16 & 0xff), (int)(permission >> 8 & 0xff), (int)(permission & 0xff));
		}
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

	if (strcmp(test_mode, "engine") == 0) {
		bool engine_ok;

		rlog("attempt %d: engine-only mode: no AVAudioRecorder; starting AVAudioEngine now", number);
		engine_ok = engine_attempt(number);
		rlog("attempt %d: engine-only test: %s", number, engine_ok ? "worked" : "did not work");
		((BOOL (*)(id, SEL, BOOL, id *))objc_msgSend)(session, sel("setActive:error:"), NO, (id *)0);
		return engine_ok;
	}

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
		if (started) {
			bool engine_ok = engine_attempt(number);

			rlog("attempt %d: engine test: %s", number, engine_ok ? "worked" : "did not work");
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
	int probe_delay = argc > 2 ? atoi(argv[2]) : 150;	/* seconds to sleep before touching anything */
	char delay_arg[16];

	if (argc > 3) {
		test_mode = argv[3];	/* "engine": AVAudioEngine input tap only, no AVAudioRecorder before it */
	}

	if (probe_delay < 0) {
		probe_delay = 0;
	}
	snprintf(delay_arg, sizeof(delay_arg), "%d", probe_delay);
	if (strstr(argv[0], "rectest_ent") != NULL) {
		prog_tag = " ent";
	}
	(void)signal(SIGPIPE, SIG_IGN);
	clock_gettime(CLOCK_MONOTONIC, &started);
	rlog("start (pid %d, uid %u, gid %u, up to %d attempts, first probe after %d s)", getpid(), (unsigned)getuid(), (unsigned)getgid(), attempts, probe_delay);
	if (probe_delay > 0) {
		rlog("putting the first probe off by %d s: nothing here touches /dev/hakios-mic, TCC or AVAudioSession before that", probe_delay);
		sleep(probe_delay);
		rlog("waited %d s; probing now", probe_delay);
	}
	/* Also run the same probe signed with the microphone entitlement, if that copy is installed. */
	if (prog_tag[0] == 0 && access("/usr/bin/rectest_ent", X_OK) == 0) {
		pid_t ent = fork();

		if (ent == 0) {
			if (argc > 3) {
				execl("/usr/bin/rectest_ent", "rectest_ent", argv[1] ? argv[1] : "90", delay_arg, argv[3], (char *)NULL);
			} else {
				execl("/usr/bin/rectest_ent", "rectest_ent", argv[1] ? argv[1] : "90", delay_arg, (char *)NULL);
			}
			_exit(127);
		}
		rlog("also running /usr/bin/rectest_ent (pid %d): the same probe signed with com.apple.private.tcc.allow = kTCCServiceMicrophone",
		    (int)ent);
	}
	for (i = 1; i <= attempts; i++) {
		pid_t child;
		int status = 0;

		sleep(8);
		if (i == 1 || i % 10 == 1) {
			tcc_look();
			tcc_db_look();
			mic_probe_kernel();
		}
		if (i <= 8 || i % 10 == 1) {
			entitlements_look();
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
