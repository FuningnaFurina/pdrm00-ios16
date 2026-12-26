// hal/vmhook.m -- VoiceMemos recording diagnostics hook for the HakiOS iOS 16 port.
//
// Loaded into /Applications/VoiceMemos.app/VoiceMemos through an added LC_LOAD_DYLIB
// (@executable_path/libvmhook.dylib).  It logs, to /dev/console (the HakiOS serial
// console) and stderr:
//   * its own environment (pid, uid, home, bundle id, group container)
//   * the VoiceMemos recording call chain (VMAudioRecorderImp / VMAudioService /
//     RCSSavedRecordingService / RCMainViewController) with every NSError
//   * the AVAudioSession / AVAudioEngine calls the app makes while recording
// Nothing is altered: every wrapper forwards the exact arguments and return value
// to the original implementation.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdio.h>
#import <stdarg.h>
#import <string.h>
#import <errno.h>
#import <sys/types.h>
#include <execinfo.h>
#include <signal.h>
#include <dlfcn.h>

static void vmlog(NSString *fmt, ...) {
    @autoreleasepool {
        va_list ap;
        va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        const char *s = [msg UTF8String];
        if (!s) s = "(null)";
        char line[1600];
        int n = snprintf(line, sizeof(line), "vmhook: %s\n", s);
        if (n <= 0) return;
        if (n > (int)sizeof(line) - 1) n = (int)sizeof(line) - 1;
        int fd = open("/dev/console", O_WRONLY | O_APPEND | O_NONBLOCK);
        if (fd >= 0) {
            ssize_t w = write(fd, line, (size_t)n);
            (void)w;
            close(fd);
        }
        ssize_t w2 = write(2, line, (size_t)n);
        (void)w2;
    }
}

static NSString *vmerr(__unsafe_unretained NSError *e) {
    if (!e) return @"(nil)";
    NSString *s = [NSString stringWithFormat:@"[%@ %ld] %@", [e domain], (long)[e code], [e localizedDescription]];
    id u = [e userInfo];
    if ([u isKindOfClass:[NSDictionary class]]) {
        id under = [(NSDictionary *)u objectForKey:NSUnderlyingErrorKey];
        if ([under isKindOfClass:[NSError class]]) {
            NSError *ue = (NSError *)under;
            s = [s stringByAppendingFormat:@" / under [%@ %ld] %@", [ue domain], (long)[ue code], [ue localizedDescription]];
        }
        id dbg = [(NSDictionary *)u objectForKey:@"NSDebugDescription"];
        if ([dbg isKindOfClass:[NSString class]]) s = [s stringByAppendingFormat:@" / dbg=%@", dbg];
    }
    return s;
}

// ---- root20 diagnostics: why does +sharedApplicationModel throw? -------------
extern int csops(int pid, unsigned int ops, void *useraddr, size_t usersize);

static void vm_ent_probe(void) {
    unsigned char buf[8192];
    int n = csops(getpid(), 7 /* CS_OPS_ENTITLEMENTS_BLOB */, buf, sizeof(buf));
    vmlog(@"csops entitlements -> %d", n);
    if (n > 0) {
        char tmp[8193];
        size_t l = (size_t)n < sizeof(tmp) - 1 ? (size_t)n : sizeof(tmp) - 1;
        memcpy(tmp, buf, l);
        tmp[l] = 0;
        vmlog(@"  blob %d bytes: application-groups=%d tcc.allow=%d container-required=%d",
              n, strstr(tmp, "application-groups") != NULL,
              strstr(tmp, "tcc.allow") != NULL,
              strstr(tmp, "container-required") != NULL);
    }
}

static void vm_sectask_probe(void) {
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_GLOBAL);
    if (!sec) { vmlog(@"sectask: Security not loadable"); return; }
    typedef const void *(*create_fn)(void *);
    typedef void *(*get_fn)(const void *, const void *, void *);
    create_fn cf = (create_fn)dlsym(sec, "SecTaskCreateFromSelf");
    get_fn gf = (get_fn)dlsym(sec, "SecTaskCopyValueForEntitlement");
    if (!cf || !gf) { vmlog(@"sectask: symbols missing"); return; }
    const void *task = cf(NULL);
    id v = (__bridge_transfer id)gf(task, (__bridge const void *)@"com.apple.security.application-groups", NULL);
    vmlog(@"SecTask application-groups: %@", v);
}

static void vm_uncaught(NSException *e) {
    vmlog(@"UNCAUGHT %@: %@", e.name, e.reason);
    vmlog(@"UNCAUGHT stack: %@", [e callStackSymbols]);
}

static id (*o_ns_exc_init)(__unsafe_unretained id, SEL, __unsafe_unretained id, __unsafe_unretained id, __unsafe_unretained id);
static id h_ns_exc_init(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id name, __unsafe_unretained id reason, __unsafe_unretained id userInfo) {
    vmlog(@"NSException init %@: %@", name, reason);
    return o_ns_exc_init(self, _cmd, name, reason, userInfo);
}

static NSURL *(*o_fm_group)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static NSURL *h_fm_group(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ident) {
    NSURL *u = o_fm_group(self, _cmd, ident);
    vmlog(@"NSFileManager containerURLForSecurityApplicationGroupIdentifier:%@ -> %@", ident, u);
    return u;
}

static id (*o_rc_sharedContainer)(id, SEL);
static id h_rc_sharedContainer(id self, SEL _cmd) {
    vmlog(@"+[RCPersistentContainer sharedContainer] enter");
    id r = nil;
    @try {
        r = o_rc_sharedContainer(self, _cmd);
        vmlog(@"  sharedContainer -> %p", (__bridge void *)r);
    } @catch (NSException *e) {
        vmlog(@"  sharedContainer CAUGHT %@: %@", e.name, e.reason);
        @throw;
    }
    return r;
}

static id (*o_ram_init)(__unsafe_unretained id, SEL, __unsafe_unretained id, long);
static id h_ram_init(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id container, long ctype) {
    vmlog(@"-[RCApplicationModel initWithContainer:%@ concurrencyType:%ld] enter", container, ctype);
    id r = nil;
    @try {
        r = o_ram_init(self, _cmd, container, ctype);
        vmlog(@"  initWithContainer ok %p", (__bridge void *)r);
    } @catch (NSException *e) {
        vmlog(@"  initWithContainer CAUGHT %@: %@", e.name, e.reason);
        @throw;
    }
    return r;
}

static void vm_hook_class_method(Class cls, const char *selname, IMP repl, IMP *oldp, const char *label) {
    if (!cls) { vmlog(@"! hookcm: no class for %s", label); return; }
    Method m = class_getClassMethod(cls, sel_registerName(selname));
    if (!m) { vmlog(@"! hookcm: +[%s %s] not found", class_getName(cls), selname); return; }
    *oldp = method_setImplementation(m, repl);
    vmlog(@"hook +[%s %s] types=%s", class_getName(cls), selname, method_getTypeEncoding(m));
}

// Install `repl` on -[cls selname], remembering the previous IMP in `old`.  If the
// method is inherited the superclass Method is patched in place (shared), which is
// what we want.  The old IMP is stored with the wrapper's exact function type.
#define HOOK(cls, selname, repl, old) do { \
    Class _c = (cls); \
    if (!_c) { vmlog(@"! hook: no class for %s", selname); } \
    else { \
        Method _m = class_getInstanceMethod(_c, sel_registerName(selname)); \
        if (!_m) { vmlog(@"! hook: -[%s %s] not found", class_getName(_c), selname); } \
        else { \
            old = (__typeof__(old))method_setImplementation(_m, (IMP)(repl)); \
            vmlog(@"hook -[%s %s] types=%s", class_getName(_c), selname, method_getTypeEncoding(_m)); \
        } \
    } \
} while (0)

static Class vm_audio_session_class(void) {
    /* Do NOT call +[AVAudioSession sharedInstance] here: this runs in a dyld
       constructor and triggering the audio-session XPC client at that point
       left VoiceMemos hanging in launch and aborting.  AVAudioSession is a
       direct dependency of VoiceMemos, so its class already exists. */
    return NSClassFromString(@"AVAudioSession");
}

static void vm_crash_handler(int sig) {
    void *bt[48];
    int n = backtrace(bt, 48);
    char line[512];
    int l = snprintf(line, sizeof(line), "vmhook: CRASH sig %d pid %d\n", sig, getpid());
    int fd = open("/dev/console", O_WRONLY | O_APPEND | O_NONBLOCK);
    if (fd >= 0) { ssize_t w = write(fd, line, (size_t)l); (void)w; }
    ssize_t w2 = write(2, line, (size_t)l); (void)w2;
    for (int i = 0; i < n; i++) {
        Dl_info di;
        const char *fn = "?";
        unsigned long off = 0;
        if (dladdr(bt[i], &di) && di.dli_fname) {
            fn = di.dli_fname;
            off = (unsigned long)((char *)bt[i] - (char *)di.dli_fbase);
            if (di.dli_sname) {
                l = snprintf(line, sizeof(line), "vmhook: bt[%d] %s+0x%lx (%s)\n", i, fn, off, di.dli_sname);
            } else {
                l = snprintf(line, sizeof(line), "vmhook: bt[%d] %s+0x%lx\n", i, fn, off);
            }
        } else {
            l = snprintf(line, sizeof(line), "vmhook: bt[%d] %p\n", i, bt[i]);
        }
        if (fd >= 0) { ssize_t w = write(fd, line, (size_t)l); (void)w; }
        w2 = write(2, line, (size_t)l); (void)w2;
    }
    if (fd >= 0) close(fd);
    signal(sig, SIG_DFL);
    raise(sig);
}

#pragma mark - AVAudioSession wrappers

static BOOL (*o_as_setCategoryMode)(__unsafe_unretained id, SEL, __unsafe_unretained id, __unsafe_unretained id, NSUInteger, NSUInteger, NSError **);
static BOOL h_as_setCategoryMode(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id cat, __unsafe_unretained id mode, NSUInteger policy, NSUInteger options, NSError **errp) {
    vmlog(@"AVAudioSession setCategory:%@ mode:%@ routeSharingPolicy:%lu options:0x%lx", cat, mode, (unsigned long)policy, (unsigned long)options);
    BOOL r = o_as_setCategoryMode(self, _cmd, cat, mode, policy, options, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setCategory)(__unsafe_unretained id, SEL, __unsafe_unretained id, NSError **);
static BOOL h_as_setCategory(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id cat, NSError **errp) {
    vmlog(@"AVAudioSession setCategory:%@", cat);
    BOOL r = o_as_setCategory(self, _cmd, cat, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setMode)(__unsafe_unretained id, SEL, __unsafe_unretained id, NSError **);
static BOOL h_as_setMode(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id mode, NSError **errp) {
    vmlog(@"AVAudioSession setMode:%@", mode);
    BOOL r = o_as_setMode(self, _cmd, mode, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setPrefers)(__unsafe_unretained id, SEL, BOOL, NSError **);
static BOOL h_as_setPrefers(__unsafe_unretained id self, SEL _cmd, BOOL v, NSError **errp) {
    vmlog(@"AVAudioSession setPrefersNoInterruptionsFromSystemAlerts:%d", (int)v);
    BOOL r = o_as_setPrefers(self, _cmd, v, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setEligible)(__unsafe_unretained id, SEL, BOOL, NSError **);
static BOOL h_as_setEligible(__unsafe_unretained id self, SEL _cmd, BOOL v, NSError **errp) {
    vmlog(@"AVAudioSession setEligibleForBTSmartRoutingConsideration:%d", (int)v);
    BOOL r = o_as_setEligible(self, _cmd, v, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setActive)(__unsafe_unretained id, SEL, BOOL, NSUInteger, NSError **);
static BOOL h_as_setActive(__unsafe_unretained id self, SEL _cmd, BOOL active, NSUInteger options, NSError **errp) {
    vmlog(@"AVAudioSession setActive:%d withOptions:0x%lx", (int)active, (unsigned long)options);
    BOOL r = o_as_setActive(self, _cmd, active, options, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_as_setActiveSimple)(__unsafe_unretained id, SEL, BOOL, NSError **);
static BOOL h_as_setActiveSimple(__unsafe_unretained id self, SEL _cmd, BOOL active, NSError **errp) {
    vmlog(@"AVAudioSession setActive:%d", (int)active);
    BOOL r = o_as_setActiveSimple(self, _cmd, active, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

#pragma mark - AVAudioEngine / AVAudioNode wrappers

static BOOL (*o_ae_start)(__unsafe_unretained id, SEL, NSError **);
static BOOL h_ae_start(__unsafe_unretained id self, SEL _cmd, NSError **errp) {
    vmlog(@"AVAudioEngine startAndReturnError: (%@)", NSStringFromClass(object_getClass(self)));
    BOOL r = o_ae_start(self, _cmd, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static void (*o_ae_prepare)(__unsafe_unretained id, SEL);
static void h_ae_prepare(__unsafe_unretained id self, SEL _cmd) {
    vmlog(@"AVAudioEngine prepare (%@)", NSStringFromClass(object_getClass(self)));
    o_ae_prepare(self, _cmd);
    vmlog(@"  prepare returned");
}

static void (*o_an_installTap)(__unsafe_unretained id, SEL, NSUInteger, unsigned int, __unsafe_unretained id, __unsafe_unretained id);
static void h_an_installTap(__unsafe_unretained id self, SEL _cmd, NSUInteger bus, unsigned int bufsize, __unsafe_unretained id fmt, __unsafe_unretained id blk) {
    vmlog(@"AVAudioNode installTapOnBus:%lu bufferSize:%u format:%@ node=%@", (unsigned long)bus, bufsize, fmt, NSStringFromClass(object_getClass(self)));
    o_an_installTap(self, _cmd, bus, bufsize, fmt, blk);
    vmlog(@"  tap installed");
}

#pragma mark - VoiceMemos wrappers

static BOOL (*o_ri_start)(__unsafe_unretained id, SEL);
static BOOL h_ri_start(__unsafe_unretained id self, SEL _cmd) {
    vmlog(@"VMAudioRecorderImp startRecording enter");
    BOOL r = o_ri_start(self, _cmd);
    vmlog(@"VMAudioRecorderImp startRecording -> %d", (int)r);
    return r;
}

static void (*o_ri_setError)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static void h_ri_setError(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id e) {
    vmlog(@"VMAudioRecorderImp setRecordingError: %@", vmerr(e));
    o_ri_setError(self, _cmd, e);
}

static void (*o_ri_setState)(__unsafe_unretained id, SEL, NSInteger);
static void h_ri_setState(__unsafe_unretained id self, SEL _cmd, NSInteger st) {
    vmlog(@"VMAudioRecorderImp setCurrentState:%ld", (long)st);
    o_ri_setState(self, _cmd, st);
}

static void (*o_ri_setTarget)(__unsafe_unretained id, SEL, NSInteger);
static void h_ri_setTarget(__unsafe_unretained id self, SEL _cmd, NSInteger st) {
    vmlog(@"VMAudioRecorderImp setTargetState:%ld", (long)st);
    o_ri_setTarget(self, _cmd, st);
}

static void (*o_vm_setError)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static void h_vm_setError(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id e) {
    vmlog(@"VMAudioService setRecordingError: %@", vmerr(e));
    o_vm_setError(self, _cmd, e);
}

static void (*o_vm_startWithController)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static void h_vm_startWithController(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ctl) {
    vmlog(@"VMAudioService startRecordingWithController:%p", (__bridge void *)ctl);
    o_vm_startWithController(self, _cmd, ctl);
    vmlog(@"VMAudioService startRecordingWithController returned");
}

static BOOL (*o_vm_isEnabled)(__unsafe_unretained id, SEL, NSError **);
static BOOL h_vm_isEnabled(__unsafe_unretained id self, SEL _cmd, NSError **errp) {
    BOOL r = o_vm_isEnabled(self, _cmd, errp);
    vmlog(@"VMAudioService isRecordingEnabled -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static BOOL (*o_vm_activate)(__unsafe_unretained id, SEL, __unsafe_unretained id, BOOL, NSError **);
static BOOL h_vm_activate(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id queue, BOOL recording, NSError **errp) {
    vmlog(@"VMAudioService __activateAudioSessionOnQueue:recording:%d", (int)recording);
    BOOL r = o_vm_activate(self, _cmd, queue, recording, errp);
    vmlog(@"  activate -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static void (*o_vm_activateForRec)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static void h_vm_activateForRec(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id blk) {
    vmlog(@"VMAudioService _activateAudioSessionForRecordingWithCompletion:");
    o_vm_activateForRec(self, _cmd, blk);
    vmlog(@"  _activateAudioSessionForRecordingWithCompletion returned");
}

static void *(*o_vm_newEngine)(__unsafe_unretained id, SEL);
static void *h_vm_newEngine(__unsafe_unretained id self, SEL _cmd) {
    vmlog(@"VMAudioService _newRecordingEngine");
    void *r = o_vm_newEngine(self, _cmd);
    vmlog(@"  -> %p", r);
    return r;
}

static void *(*o_vm_recSettings)(__unsafe_unretained id, SEL, void *, NSError **);
static void *h_vm_recSettings(__unsafe_unretained id self, SEL _cmd, void *engine, NSError **errp) {
    vmlog(@"VMAudioService _recordingSettingsForAudioEngine:%p", engine);
    void *r = o_vm_recSettings(self, _cmd, engine, errp);
    vmlog(@"  -> %p %@ settings=%@", r, vmerr(errp ? *errp : nil), (__bridge id)r);
    return r;
}

static BOOL (*o_vm_switch)(__unsafe_unretained id, SEL, void *, __unsafe_unretained id, NSError **);
static BOOL h_vm_switch(__unsafe_unretained id self, SEL _cmd, void *engine, __unsafe_unretained id settings, NSError **errp) {
    vmlog(@"VMAudioService _switchEngine:%p audioSettings:%@", engine, settings);
    BOOL r = o_vm_switch(self, _cmd, engine, settings, errp);
    vmlog(@"  -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static void (*o_vm_prepare)(__unsafe_unretained id, SEL, void *, __unsafe_unretained id, void *);
static void h_vm_prepare(__unsafe_unretained id self, SEL _cmd, void *engine, __unsafe_unretained id ctl, void *writer) {
    vmlog(@"VMAudioService _prepareWithRecordingEngine:%p controller:%p assetWriter:%p", engine, (__bridge void *)ctl, writer);
    o_vm_prepare(self, _cmd, engine, ctl, writer);
    vmlog(@"  prepare done");
}

static BOOL (*o_vm_startImpl)(__unsafe_unretained id, SEL, __unsafe_unretained id, NSError **);
static BOOL h_vm_startImpl(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id ctl, NSError **errp) {
    vmlog(@"VMAudioService _startRecordingWithController:%p error:", (__bridge void *)ctl);
    BOOL r = o_vm_startImpl(self, _cmd, ctl, errp);
    vmlog(@"  _startRecordingWithController -> %d %@", (int)r, vmerr(errp ? *errp : nil));
    return r;
}

static void (*o_vm_play)(__unsafe_unretained id, SEL, __unsafe_unretained id, __unsafe_unretained id);
static void h_vm_play(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id rid, __unsafe_unretained id ctl) {
    vmlog(@"VMAudioService _playStartRecordingSoundEffectThenStartRecording:%@ controller:%p", rid, (__bridge void *)ctl);
    o_vm_play(self, _cmd, rid, ctl);
    vmlog(@"  play/sound effect done");
}

static void *(*o_rs_prepare)(__unsafe_unretained id, SEL, __unsafe_unretained id, NSError **);
static void *h_rs_prepare(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id url, NSError **errp) {
    vmlog(@"RCSSavedRecordingService prepareToCaptureToCompositionAVURL:%@", url);
    void *r = o_rs_prepare(self, _cmd, url, errp);
    vmlog(@"  prepare -> %p %@", r, vmerr(errp ? *errp : nil));
    return r;
}

static void *(*o_rs_open)(__unsafe_unretained id, SEL, __unsafe_unretained id, __unsafe_unretained id, __unsafe_unretained id, NSError **);
static void *h_rs_open(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id url, __unsafe_unretained id settings, __unsafe_unretained id metadata, NSError **errp) {
    vmlog(@"RCSSavedRecordingService openAudioFile:%@ settings:%@ metadata:%@", url, settings, metadata);
    void *r = o_rs_open(self, _cmd, url, settings, metadata, errp);
    vmlog(@"  open -> %p %@", r, vmerr(errp ? *errp : nil));
    return r;
}

static void *(*o_rs_endAccess)(__unsafe_unretained id, SEL, __unsafe_unretained id, NSError **);
static void *h_rs_endAccess(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id token, NSError **errp) {
    vmlog(@"RCSSavedRecordingService endAccessSessionWithToken:%p", (__bridge void *)token);
    void *r = o_rs_endAccess(self, _cmd, token, errp);
    vmlog(@"  end -> %p %@", r, vmerr(errp ? *errp : nil));
    return r;
}

static void (*o_rc_setError)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static void h_rc_setError(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id e) {
    vmlog(@"RCMainControllerHelper setRecordingError: %@", vmerr(e));
    o_rc_setError(self, _cmd, e);
}

static void (*o_rc_toggle)(__unsafe_unretained id, SEL);
static void h_rc_toggle(__unsafe_unretained id self, SEL _cmd) {
    vmlog(@"RCMainViewController toggleRecording");
    o_rc_toggle(self, _cmd);
    vmlog(@"  toggleRecording returned");
}

// CoreMedia's Fig sandbox registration (fsbxpc_sandboxRegisterURLCommon) does
// open(O_RDONLY) + realpath on the output URL before AVAssetWriter can start.
// The recordings URL does not exist yet at that point, so openAudioFile in
// voicememod fails with OSStatus -17508.  Pre-create an empty file at the URL
// the app just produced (the daemon later opens and writes it for real).
static NSURL *(*o_rcm_stdURL)(__unsafe_unretained id, SEL, __unsafe_unretained id);
static NSURL *h_rcm_stdURL(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained id date) {
    NSURL *u = o_rcm_stdURL(self, _cmd, date);
    if (u && [u isFileURL]) {
        const char *p = [[u path] fileSystemRepresentation];
        int fd = p ? open(p, O_WRONLY | O_CREAT, 0644) : -1;
        int e = errno;
        if (fd >= 0) close(fd);
        vmlog(@"stdURL %@ -> precreate %s (%s errno=%d)", [u path], fd >= 0 ? "ok" : "FAIL", fd >= 0 ? "" : strerror(e), fd >= 0 ? 0 : e);
    } else {
        vmlog(@"stdURL -> %@", u);
    }
    return u;
}

#pragma mark - installation

__attribute__((constructor)) static void vmhook_init(void) {
    @autoreleasepool {
        vmlog(@"begin");
        signal(SIGABRT, vm_crash_handler);
        signal(SIGSEGV, vm_crash_handler);
        signal(SIGBUS, vm_crash_handler);
        signal(SIGILL, vm_crash_handler);
        vmlog(@"loaded pid=%d uid=%d euid=%d home=%@ bundle=%@", getpid(), getuid(), geteuid(),
              NSHomeDirectory(), [[NSBundle mainBundle] bundleIdentifier]);
        NSURL *g = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:@"group.com.apple.VoiceMemos.shared"];
        vmlog(@"group container: %@", g);
        vm_ent_probe();
        vm_sectask_probe();
        NSSetUncaughtExceptionHandler(vm_uncaught);

        Class exc = NSClassFromString(@"NSException");
        HOOK(exc, "initWithName:reason:userInfo:", h_ns_exc_init, o_ns_exc_init);
        Class fm = NSClassFromString(@"NSFileManager");
        HOOK(fm, "containerURLForSecurityApplicationGroupIdentifier:", h_fm_group, o_fm_group);
        Class pc = NSClassFromString(@"RCPersistentContainer");
        vm_hook_class_method(pc, "sharedContainer", (IMP)h_rc_sharedContainer, (IMP *)&o_rc_sharedContainer, "RCPersistentContainer sharedContainer");
        Class ram = NSClassFromString(@"RCApplicationModel");
        HOOK(ram, "initWithContainer:concurrencyType:", h_ram_init, o_ram_init);

        Class asc = vm_audio_session_class();
        vmlog(@"AVAudioSession class: %@", NSStringFromClass(asc));
        HOOK(asc, "setCategory:mode:routeSharingPolicy:options:error:", h_as_setCategoryMode, o_as_setCategoryMode);
        HOOK(asc, "setCategory:error:", h_as_setCategory, o_as_setCategory);
        HOOK(asc, "setMode:error:", h_as_setMode, o_as_setMode);
        HOOK(asc, "setPrefersNoInterruptionsFromSystemAlerts:error:", h_as_setPrefers, o_as_setPrefers);
        HOOK(asc, "setEligibleForBTSmartRoutingConsideration:error:", h_as_setEligible, o_as_setEligible);
        HOOK(asc, "setActive:withOptions:error:", h_as_setActive, o_as_setActive);
        HOOK(asc, "setActive:error:", h_as_setActiveSimple, o_as_setActiveSimple);

        Class ae = NSClassFromString(@"AVAudioEngine");
        HOOK(ae, "startAndReturnError:", h_ae_start, o_ae_start);
        HOOK(ae, "prepare", h_ae_prepare, o_ae_prepare);
        Class an = NSClassFromString(@"AVAudioNode");
        HOOK(an, "installTapOnBus:bufferSize:format:block:", h_an_installTap, o_an_installTap);

        Class ri = NSClassFromString(@"VMAudioRecorderImp");
        HOOK(ri, "startRecording", h_ri_start, o_ri_start);
        HOOK(ri, "setRecordingError:", h_ri_setError, o_ri_setError);
        HOOK(ri, "setCurrentState:", h_ri_setState, o_ri_setState);
        HOOK(ri, "setTargetState:", h_ri_setTarget, o_ri_setTarget);

        Class vs = NSClassFromString(@"VMAudioService");
        HOOK(vs, "setRecordingError:", h_vm_setError, o_vm_setError);
        HOOK(vs, "startRecordingWithController:", h_vm_startWithController, o_vm_startWithController);
        HOOK(vs, "isRecordingEnabled:", h_vm_isEnabled, o_vm_isEnabled);
        HOOK(vs, "__activateAudioSessionOnQueue:recording:error:", h_vm_activate, o_vm_activate);
        HOOK(vs, "_activateAudioSessionForRecordingWithCompletion:", h_vm_activateForRec, o_vm_activateForRec);
        HOOK(vs, "_newRecordingEngine", h_vm_newEngine, o_vm_newEngine);
        HOOK(vs, "_recordingSettingsForAudioEngine:error:", h_vm_recSettings, o_vm_recSettings);
        HOOK(vs, "_switchEngine:audioSettings:error:", h_vm_switch, o_vm_switch);
        HOOK(vs, "_prepareWithRecordingEngine:controller:assetWriter:", h_vm_prepare, o_vm_prepare);
        HOOK(vs, "_startRecordingWithController:error:", h_vm_startImpl, o_vm_startImpl);
        HOOK(vs, "_playStartRecordingSoundEffectThenStartRecording:controller:", h_vm_play, o_vm_play);

        Class rs = NSClassFromString(@"RCSSavedRecordingService");
        HOOK(rs, "prepareToCaptureToCompositionAVURL:error:", h_rs_prepare, o_rs_prepare);
        HOOK(rs, "openAudioFile:settings:metadata:error:", h_rs_open, o_rs_open);
        HOOK(rs, "endAccessSessionWithToken:error:", h_rs_endAccess, o_rs_endAccess);

        Class rh = NSClassFromString(@"RCMainControllerHelper");
        HOOK(rh, "setRecordingError:", h_rc_setError, o_rc_setError);
        Class rv = NSClassFromString(@"RCMainViewController");
        HOOK(rv, "toggleRecording", h_rc_toggle, o_rc_toggle);
        Class rcm = NSClassFromString(@"RCSavedRecordingsModel");
        if (!rcm) {
            vmlog(@"! hookcm: RCSavedRecordingsModel missing");
        } else {
            vm_hook_class_method(rcm, "standardURLForRecordingWithCreationDate:", (IMP)h_rcm_stdURL, (IMP *)&o_rcm_stdURL, "RCSavedRecordingsModel standardURLForRecordingWithCreationDate:");
        }

        vmlog(@"hooks installed");
    }
}
