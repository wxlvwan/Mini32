#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>
#include <IOKit/graphics/IOGraphicsTypes.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include "mini.h"

// Only dynamic class lookup. These are local descriptions of undocumented
// Objective-C messages, not a public SDK contract. Target ABI: Darwin arm64.
@protocol MDescriptor
@property(copy) NSString *name;
@property(strong) id queue;
@property unsigned int vendorID, productID, serialNum, serialNumber;
@property unsigned int maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property CGPoint whitePoint, redPrimary, greenPrimary, bluePrimary;
@end
@protocol MMode
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@protocol MSettings
@property unsigned int hiDPI;
@property(strong) NSArray *modes;
@end
@protocol MDisplay
- (instancetype)initWithDescriptor:(id)desc;
- (BOOL)applySettings:(id)settings;
@property(readonly) unsigned int displayID;
@end

static id<MDisplay> retainedScreen;
static NSString *flagPath;
static Mini state;
static dispatch_source_t termSource, intSource, usr1Source;
static NSString *label(const char *s) { return [NSString stringWithUTF8String:s]; }
static Screen withMode(Screen s, CGDisplayModeRef mode) {
    s.w = CGDisplayModeGetWidth(mode);
    s.h = CGDisplayModeGetHeight(mode);
    s.pw = CGDisplayModeGetPixelWidth(mode);
    s.ph = CGDisplayModeGetPixelHeight(mode);
    s.hz = CGDisplayModeGetRefreshRate(mode);
    s.modeID = CGDisplayModeGetIODisplayModeID(mode);
    return s;
}
static Snapshot scan(void) {
    Snapshot v = {0};
    CGDirectDisplayID ids[MAX_SCREENS];
    uint32_t n = 0;
    if (CGGetOnlineDisplayList(MAX_SCREENS, ids, &n) != kCGErrorSuccess ||
        n >= MAX_SCREENS) return v; // Never treat a possibly truncated list as safe.
    v.ok = true;
    v.n = n;
    for (uint32_t i = 0; i < n; ++i) {
        CGDirectDisplayID did = ids[i];
        Screen *s = &v.list[i];
        s->id = did;
        s->vendor = CGDisplayVendorNumber(did);
        s->model = CGDisplayModelNumber(did);
        s->serial = CGDisplaySerialNumber(did);
        // Vendor and product of the connected HISENSE. Never write an
        // arbitrary 4K display, built-in panel, or unidentified HDMI adapter.
        s->hisense = s->vendor == 0x20a3 && s->model == 47 && !CGDisplayIsBuiltin(did);
        bool hardware = CGDisplayIsInHWMirrorSet(did);
        s->mirror = CGDisplayIsInMirrorSet(did) || hardware;
        s->main = CGDisplayIsMain(did);
        if (s->mirror) {
            s->mirrorOf = CGDisplayMirrorsDisplay(did);
            if (hardware && !s->mirrorOf && !s->main)
                s->mirrorOf = CGDisplayPrimaryDisplay(did);
            if (s->mirrorOf == did) s->mirrorOf = 0;
        }
        s->active = CGDisplayIsActive(did);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(did);
        if (mode) {
            *s = withMode(*s, mode);
            CGDisplayModeRelease(mode);
        }
    }
    return v;
}
// A borrowed entry must not outlive its array. Keep exactly one retained
// reference to the pre-change mode until stop, switch, failure, or quit.
static CGDisplayModeRef findMode(Screen host, ProfileID id) {
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES};
    CGDisplayModeRef best = NULL;
    int high = 0;
    for (int pass = 0; pass < 2 && !best; ++pass) {
        CFArrayRef modes = CGDisplayCopyAllDisplayModes(host.id,
            pass ? (__bridge CFDictionaryRef)options : NULL);
        if (!modes) continue;
        for (CFIndex i = 0; i < CFArrayGetCount(modes); ++i) {
            CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
            if (!mode) continue;
            int score = modeScore(withMode(host, mode), id, CGDisplayModeIsUsableForDesktopGUI(mode),
                                  (CGDisplayModeGetIOFlags(mode) & kDisplayModeInterlacedFlag) != 0, host.hz);
            if (score > high) {
                if (best) CGDisplayModeRelease(best);
                best = CGDisplayModeRetain(mode);
                high = score;
            }
        }
        CFRelease(modes);
    }
    return best;
}
static void discardMode(void *saved) {
    CGDisplayModeRelease((CGDisplayModeRef)saved);
}
static const char *changeMode(Screen host, ProfileID id, ModeChange *change) {
    if (retainedScreen || change->saved) return "仍有旧屏或切换任务，已取消";
    Snapshot before = scan();
    if (!canChangeMode(&before, host, id)) return "海信主屏已变化，未切换";
    CGDisplayModeRef target = findMode(host, id);
    if (!target) return "未找到匹配的 2 倍 HiDPI、60 Hz 主屏模式，已保留原桌面";
    CGDisplayModeRef original = CGDisplayCopyDisplayMode(host.id);
    Snapshot last = scan();
    if (!original || !canChangeMode(&last, host, id) ||
        !canChangeMode(&last, withMode(host, original), id) || retainedScreen) {
        if (original) CGDisplayModeRelease(original);
        CGDisplayModeRelease(target);
        return "切换前主屏发生变化，已取消";
    }
    change->saved = original;
    change->discard = discardMode;
    change->target = withMode(host, target);
    // App-lifetime only. No permanent display transaction or mirror changes.
    CGError result = CGDisplaySetDisplayMode(host.id, target, NULL);
    CGDisplayModeRelease(target);
    return result == kCGErrorSuccess ? NULL : "macOS 拒绝切换主屏分辨率，已取消";
}
static const char *restoreMode(Screen host, const ModeChange *change, bool immediate) {
    CGDisplayModeRef original = (CGDisplayModeRef)change->saved;
    Snapshot latest = scan();
    UndoAction action = undoAction(&latest, host, change, immediate);
    const char *error = NULL;
    if (action == UNDO_UNSAFE || retainedScreen) {
        error = "屏幕或模式已变化，未覆盖当前设置，请检查主屏";
    } else if (action == UNDO_APPLY) {
        CGError result = CGDisplaySetDisplayMode(host.id, original, NULL);
        Snapshot after = scan();
        if (result != kCGErrorSuccess || undoAction(&after, host, change, false) != UNDO_ALREADY)
            error = "未能确认恢复，请在系统设置中选回原分辨率";
    }
    CGDisplayModeRelease(original);
    return error;
}
static void drop(void) { retainedScreen = nil; }
static bool sameLayoutHost(Screen a, Screen b) {
    return a.id && b.id && a.id == b.id && a.vendor == b.vendor &&
           a.model == b.model && a.serial == b.serial && a.hisense && b.hisense;
}
static bool layoutPair(Snapshot v, Screen host, uint32_t owned, Screen *outHost, Screen *outOwn) {
    if (!v.ok || v.n != 2 || !owned || !host.id) return false;
    Screen foundHost = {0}, foundOwn = {0};
    for (unsigned i = 0; i < v.n; ++i) {
        Screen s = v.list[i];
        if (s.id == owned && !foundOwn.id) foundOwn = s;
        else if (sameLayoutHost(s, host) && !foundHost.id) foundHost = s;
        else return false;
    }
    if (!foundHost.id || !foundOwn.id || foundOwn.hisense) return false;
    *outHost = foundHost;
    *outOwn = foundOwn;
    return true;
}
static bool isReverseMirror(Screen tv, Screen own) {
    return own.mirror && (own.mirrorOf == tv.id || (!own.mirrorOf && !own.active && tv.mirror));
}
// App-lifetime only. Restricted to this process's virtual display and the
// session-verified Hisense. Never writes permanent display preferences.
static const char *setLayout(Screen host, uint32_t owned, bool mirror, bool virtualMain) {
    if (!retainedScreen || retainedScreen.displayID != owned)
        return "虚拟屏已丢失，未改布局";
    Snapshot v = scan();
    Screen tv = {0}, own = {0};
    if (!layoutPair(v, host, owned, &tv, &own))
        return "屏幕数量或身份不符，未改布局";
    CGDisplayConfigRef cfg = NULL;
    if (CGBeginDisplayConfiguration(&cfg) != kCGErrorSuccess)
        return "无法开始显示配置";
    CGError err = kCGErrorSuccess;
    bool reverseMirror = own.mirrorOf != 0 || isReverseMirror(tv, own);
    if (mirror) {
        // Virtual display is always the mirror source (main desktop for RustDesk).
        if (reverseMirror)
            err = CGConfigureDisplayMirrorOfDisplay(cfg, owned, kCGNullDirectDisplay);
        if (err == kCGErrorSuccess)
            err = CGConfigureDisplayMirrorOfDisplay(cfg, tv.id, owned);
    } else {
        if (tv.mirror && (tv.mirrorOf || !reverseMirror))
            err = CGConfigureDisplayMirrorOfDisplay(cfg, tv.id, kCGNullDirectDisplay);
        if (err == kCGErrorSuccess && reverseMirror)
            err = CGConfigureDisplayMirrorOfDisplay(cfg, owned, kCGNullDirectDisplay);
        if (err == kCGErrorSuccess) {
            uint32_t mainID = virtualMain ? owned : tv.id;
            uint32_t sideID = virtualMain ? tv.id : owned;
            size_t hostW = (!tv.mirror && tv.w) ? tv.w : host.w;
            size_t mainW = virtualMain ? own.w : hostW;
            int32_t x = mainW > 0 && mainW <= INT32_MAX ? (int32_t)mainW : 1920;
            err = CGConfigureDisplayOrigin(cfg, mainID, 0, 0);
            if (err == kCGErrorSuccess)
                err = CGConfigureDisplayOrigin(cfg, sideID, x, 0);
        }
    }
    if (err != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(cfg);
        return "macOS 拒绝布局配置";
    }
    if (CGCompleteDisplayConfiguration(cfg, kCGConfigureForAppOnly) != kCGErrorSuccess)
        return "macOS 未能应用同屏或扩展布局";
    return NULL;
}
static const char *undoLayout(Screen host, uint32_t owned) {
    if (!owned) return NULL;
    Snapshot v = scan();
    Screen tv = {0}, own = {0};
    if (!layoutPair(v, host, owned, &tv, &own)) return NULL;
    bool reverseMirror = isReverseMirror(tv, own);
    bool mirroring = (tv.mirror && (tv.mirrorOf == owned || (!tv.mirrorOf && !tv.active && own.mirror))) ||
                     reverseMirror;
    // Shenzhou companion extend leaves the virtual as main; restore Hisense to
    // (0,0) before drop or the next tablet profile often comes up mirrored.
    bool virtualMainExtend = !mirroring && own.main && own.active && !own.mirror && !own.mirrorOf &&
                             tv.active && !tv.main && !tv.mirror && !tv.mirrorOf;
    if (!mirroring && !virtualMainExtend) return NULL;
    CGDisplayConfigRef cfg = NULL;
    if (CGBeginDisplayConfiguration(&cfg) != kCGErrorSuccess)
        return "无法开始还原显示布局";
    CGError err = kCGErrorSuccess;
    if (mirroring) {
        if (tv.mirror && (tv.mirrorOf == owned || (!tv.mirrorOf && !tv.active)))
            err = CGConfigureDisplayMirrorOfDisplay(cfg, tv.id, kCGNullDirectDisplay);
        if (err == kCGErrorSuccess && (own.mirrorOf || reverseMirror))
            err = CGConfigureDisplayMirrorOfDisplay(cfg, owned, kCGNullDirectDisplay);
    }
    if (err == kCGErrorSuccess) {
        size_t hostW = (!tv.mirror && tv.w) ? tv.w : host.w;
        int32_t sideX = hostW > 0 && hostW <= INT32_MAX ? (int32_t)hostW : 1920;
        err = CGConfigureDisplayOrigin(cfg, tv.id, 0, 0);
        if (err == kCGErrorSuccess)
            err = CGConfigureDisplayOrigin(cfg, owned, sideX, 0);
    }
    if (err != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(cfg);
        return mirroring ? "macOS 拒绝解除镜像" : "macOS 拒绝还原海信为主屏";
    }
    if (CGCompleteDisplayConfiguration(cfg, kCGConfigureForAppOnly) != kCGErrorSuccess)
        return mirroring ? "未能解除海信镜像" : "未能还原海信为主屏";
    return NULL;
}
static uint32_t create(ProfileID profile, Screen host, const char **error) {
    *error = "旧虚拟屏尚未释放";
    if (retainedScreen) return 0;
    const Profile *p = &profiles[profile];
    @try {
        *error = "当前系统缺少虚拟屏创建接口";
        Class descriptor = NSClassFromString(@"CGVirtualDisplayDescriptor");
        Class settings = NSClassFromString(@"CGVirtualDisplaySettings");
        Class mode = NSClassFromString(@"CGVirtualDisplayMode");
        Class display = NSClassFromString(@"CGVirtualDisplay");
        if (!descriptor || !settings || !mode || !display ||
            ![display instancesRespondToSelector:@selector(initWithDescriptor:)] ||
            ![display instancesRespondToSelector:@selector(applySettings:)] ||
            ![display instancesRespondToSelector:@selector(displayID)] ||
            ![mode instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)])
            return 0;

        *error = "无法初始化虚拟屏分辨率参数";
        id<MDescriptor> d = [[descriptor alloc] init];
        id<MSettings> cfg = [[settings alloc] init];
        id<MMode> option = [(id<MMode>)[mode alloc] initWithWidth:p->w height:p->h refreshRate:HZ];
        if (!d || !cfg || !option) return 0;
        *error = "系统未接受虚拟屏参数";
        d.name = [NSString stringWithFormat:@"Mini32 %@ HiDPI", label(p->name)];
        d.queue = dispatch_get_main_queue();
        d.maxPixelsWide = SCALE * p->w;
        d.maxPixelsHigh = SCALE * p->h;
        d.sizeInMillimeters = CGSizeMake(p->w / 4.0, p->h / 4.0);
        d.vendorID = MINI_VENDOR;
        // Keep a separate, stable identity for coexistence and headless layouts.
        unsigned suffix = p->number + (host.vendor ? 0x10 : 0);
        d.productID = 0x3200 + suffix;
        d.serialNum = 320000 + suffix;
        if ([descriptor instancesRespondToSelector:@selector(setSerialNumber:)])
            d.serialNumber = 320000 + suffix;
        // sRGB / D65
        d.whitePoint = CGPointMake(0.3127, 0.3290);
        d.redPrimary = CGPointMake(0.64, 0.33);
        d.greenPrimary = CGPointMake(0.30, 0.60);
        d.bluePrimary = CGPointMake(0.15, 0.06);
        cfg.hiDPI = 1;
        cfg.modes = @[option];
        *error = "创建前屏幕状态发生变化，未建屏";
        Snapshot latest = scan();
        if (!canSubmit(&latest, host, profile)) return 0;
        *error = "无法创建虚拟屏（initWithDescriptor）";
        retainedScreen = [(id<MDisplay>)[display alloc] initWithDescriptor:d];
        if (!retainedScreen) return 0;
        *error = "系统拒绝应用显示模式（applySettings）";
        if (![retainedScreen applySettings:cfg]) return 0;
        *error = "未获得有效虚拟屏编号（displayID）";
        uint32_t did = retainedScreen.displayID;
        if (did) *error = NULL;
        return did;
    } @catch (NSException *exception) {
        fprintf(stderr, "Mini32 private API: %s\n", exception.name.UTF8String);
        return 0;
    }
}
static NSString *const hotplugKey = @"HDMIHandoffEnabled";
static bool saveHotplug(bool enabled) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:enabled forKey:hotplugKey];
    return [defaults boolForKey:hotplugKey] == enabled;
}
static bool save(bool on, ProfileID profile, Screen host, bool mirrored) {
    const char *p = flagPath.fileSystemRepresentation;
    if (!on) return unlink(p) == 0 || errno == ENOENT;
    // An empty flag is a legacy Huawei opt-in. Never leave a partial flag.
    char text[RESTORE_CAP];
    if (!encodeRestore(text, profile, host, mirrored)) return false;
    NSData *key = [NSData dataWithBytes:text length:strlen(text)];
    return [key writeToFile:flagPath options:NSDataWritingAtomic error:NULL];
}
static bool loadProfile(ProfileID *profile, Screen *host, bool *mirrored) {
    int fd = open(flagPath.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return false;
    struct stat st;
    char key[RESTORE_CAP];
    bool valid = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size >= 0 &&
                 st.st_size < (off_t)sizeof key && read(fd, key, sizeof key) == st.st_size;
    close(fd);
    if (!valid) return false;
    return decodeRestore(key, (size_t)st.st_size, profile, host, mirrored);
}
static double seconds(void) { return NSProcessInfo.processInfo.systemUptime; }
static bool transientPhase(Phase p) {
    return p != IDLE && p != LIVE && p != DIRECT && p != TV_ONLY;
}
static bool writeOwnerPID(int fd, pid_t pid) {
    if (pid <= 0 || ftruncate(fd, 0) != 0 || lseek(fd, 0, SEEK_SET) != 0) return false;
    char buf[32];
    int len = snprintf(buf, sizeof buf, "%ld\n", (long)pid);
    if (len <= 0 || (size_t)len >= sizeof buf) return false;
    size_t off = 0;
    while (off < (size_t)len) {
        ssize_t n = write(fd, buf + off, (size_t)len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        off += (size_t)n;
    }
    return true;
}
static int stopInDirectory(NSString *dir, const char *expectedExecSuffix, int (*sendSignal)(pid_t, int)) {
    NSString *lockPath = [dir stringByAppendingPathComponent:@"owner.lock"];
    int fd = open(lockPath.fileSystemRepresentation, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        fprintf(stderr, "无法打开运行锁: %s\n", strerror(errno));
        return 1;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) {
        NSString *restorePath = [dir stringByAppendingPathComponent:@"restore-v1"];
        if (unlink(restorePath.fileSystemRepresentation) != 0 && errno != ENOENT) {
            fprintf(stderr, "无法清除启动恢复标记: %s\n", strerror(errno));
            close(fd);
            return 1;
        }
        close(fd);
        fputs("Mini32 未在运行，已清除启动恢复标记\n", stdout);
        return 0;
    }
    if (errno != EWOULDBLOCK && errno != EAGAIN) {
        fprintf(stderr, "检查运行锁失败: %s\n", strerror(errno));
        close(fd);
        return 1;
    }
    char buf[32];
    ssize_t n = lseek(fd, 0, SEEK_SET) == 0 ? read(fd, buf, sizeof buf - 1) : -1;
    char *end = NULL;
    errno = 0;
    long parsed = 0;
    if (n > 0) {
        buf[n] = '\0';
        parsed = strtol(buf, &end, 10);
    }
    bool validPID = n > 0 && buf[0] >= '0' && buf[0] <= '9' && errno == 0 &&
                    parsed > 1 && parsed <= INT_MAX &&
                    end > buf && (*end == '\0' || (*end == '\n' && end[1] == '\0'));
    if (!validPID) {
        close(fd);
        fputs("检测到运行中的旧版 Mini32（无 PID 记录），请从菜单栏或活动监视器停止\n", stderr);
        return 1;
    }
    pid_t pid = (pid_t)parsed;
    if (expectedExecSuffix && expectedExecSuffix[0]) {
        char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
        memset(pathBuf, 0, sizeof pathBuf);
        int ret = proc_pidpath(pid, pathBuf, sizeof pathBuf);
        size_t pathLen = ret > 0 ? strlen(pathBuf) : 0;
        size_t suffixLen = strlen(expectedExecSuffix);
        if (pathLen < suffixLen ||
            strcmp(pathBuf + pathLen - suffixLen, expectedExecSuffix) != 0) {
            close(fd);
            fputs("锁文件记录的进程路径不匹配 Mini32，已拒绝发送信号\n", stderr);
            return 1;
        }
    }
    if (!sendSignal || sendSignal(pid, SIGUSR1) != 0) {
        int err = errno;
        close(fd);
        fprintf(stderr, "发送停止信号失败: %s\n", strerror(err));
        return 1;
    }
    close(fd);
    fputs("已通知运行中的 Mini32 停止虚拟屏并还原本次显示设置\n", stdout);
    return 0;
}

static LoginStatus loginStatus(void) {
    switch (SMAppService.mainAppService.status) {
        case SMAppServiceStatusNotRegistered: return LOGIN_OFF;
        case SMAppServiceStatusEnabled: return LOGIN_ON;
        case SMAppServiceStatusRequiresApproval: return LOGIN_PENDING;
        case SMAppServiceStatusNotFound: return LOGIN_UNAVAILABLE;
        default: return LOGIN_PENDING; // unknown status: direct the user to settings only
    }
}

@interface Controller : NSObject <NSApplicationDelegate, NSMenuDelegate> {
    NSStatusItem *icon;
    NSMenu *menu;
    NSMenuItem *statusLine, *reason, *topology, *rows[4], *choices[PROFILE_COUNT];
    NSString *choiceTitles[PROFILE_COUNT];
    NSMenuItem *keep, *stop, *toggle, *coexist, *copyFailure, *hotplug;
    NSMenuItem *layoutMirror, *layoutExtend;
    NSMenuItem *loginItem, *loginError, *loginSteps, *loginSettings, *revealApp;
    LoginStatus shownLogin;
    id<NSObject> activity;
}
- (BOOL)hasActivity;
- (void)endActivity;
- (void)event:(Event)e;
@end

static void displayReconfigured(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void *userInfo) {
    (void)display;
    if ((flags & kCGDisplayBeginConfigurationFlag) || !userInfo) return;
    Controller *controller = (__bridge Controller *)userInfo;
    if (NSThread.isMainThread) {
        [controller event:TICK];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^(void) { [controller event:TICK]; });
    }
}

@implementation Controller
- (BOOL)hasActivity { return activity != nil; }
- (void)endActivity {
    if (activity) {
        [NSProcessInfo.processInfo endActivity:activity];
        activity = nil;
    }
}
- (NSMenuItem *)item:(NSString *)title action:(SEL)action {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    it.target = self;
    it.enabled = action != NULL;
    [menu addItem:it];
    return it;
}
- (void)addDevice:(ProfileID)standard large:(ProfileID)large {
    const ProfileID pair[] = {standard, large};
    const Profile *base = &profiles[standard];
    for (unsigned i = 0; i < 2; ++i) {
        ProfileID profile = pair[i];
        const Profile *p = &profiles[profile];
        NSString *title = [NSString stringWithFormat:@"%@ %@   %u×%u  HiDPI  ·  %d Hz",
                           label(base->name), i ? @"大字" : @"标准", p->w, p->h, HZ];
        NSMenuItem *choice = [self item:title action:@selector(choose:)];
        choice.tag = (NSInteger)profile;
        NSString *tip = [NSString stringWithFormat:@"目标像素 %u×%u", SCALE*p->w, SCALE*p->h];
        if (profile == large)
            tip = [tip stringByAppendingFormat:@" · 同样铺满屏幕时，界面约放大 %.0f%%",
                   100.0 * (base->w - p->w) / p->w];
        choice.toolTip = tip;
        choices[profile] = choice;
        choiceTitles[profile] = title;
    }
}
- (void)refreshLoginItem {
    LoginStatus current = loginStatus();
    if (current != shownLogin) loginError.hidden = YES;
    shownLogin = current;
    loginItem.state = current == LOGIN_ON ? NSControlStateValueOn :
                      (current == LOGIN_PENDING ? NSControlStateValueMixed : NSControlStateValueOff);
    if (current == LOGIN_PENDING)
        loginItem.title = @"登录 Mac 后自动启动 · 待批准，打开设置…";
    else if (current == LOGIN_UNAVAILABLE)
        loginItem.title = @"系统未识别登录项 · 尝试启用自启动";
    else
        loginItem.title = @"登录 Mac 后自动启动 Mini32";
    BOOL needHelp = current == LOGIN_UNAVAILABLE || !loginError.hidden;
    loginSteps.hidden = loginSettings.hidden = revealApp.hidden = !needHelp;
}
- (void)showLoginSettings:(id)sender {
    (void)sender;
    [SMAppService openSystemSettingsLoginItems];
}
- (void)showApplication:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[NSBundle.mainBundle.bundleURL]];
}
- (void)menuNeedsUpdate:(NSMenu *)sender {
    if (sender == menu) [self refreshLoginItem];
}
- (void)loginClicked:(id)sender {
    LoginAction action = loginClick(shownLogin, loginStatus());
    loginError.hidden = YES;
    if (action == LOGIN_SETTINGS) {
        [self showLoginSettings:sender];
        return;
    }
    if (action == LOGIN_REFRESH) {
        [self refreshLoginItem];
        return;
    }
    // Only an explicit menu click can change macOS login registration.
    NSError *error = nil;
    BOOL enable = action == LOGIN_ENABLE;
    BOOL ok = enable ? [SMAppService.mainAppService registerAndReturnError:&error] :
                       [SMAppService.mainAppService unregisterAndReturnError:&error];
    [self refreshLoginItem];
    if (shownLogin != LOGIN_PENDING && shownLogin != (enable ? LOGIN_ON : LOGIN_OFF)) {
        loginError.title = ok ? @"尚未确认登录项状态，请查看系统设置" :
            [NSString stringWithFormat:@"登录项更改失败（%ld）· 请查看系统设置", (long)error.code];
        loginError.toolTip = error.localizedDescription;
        loginError.hidden = NO;
        [self refreshLoginItem];
    }
}
- (void)copyDiagnostic:(id)sender {
    (void)sender;
    if (!state.diagnostic[0]) return;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *report = [NSString stringWithFormat:@"Mini32 %@ · %@ · %@", version,
                        NSProcessInfo.processInfo.operatingSystemVersionString, label(state.diagnostic)];
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    if (![board setString:report forType:NSPasteboardTypeString]) NSBeep();
}
- (void)render {
    Mini *m = &state;
    bool timed = m->phase == COUNTDOWN || m->phase == TRIAL || m->phase == MODE_TRIAL;
    NSString *counter = timed ? [NSString stringWithFormat:@" %.0f秒", ceil(MAX(0.0, m->deadline - seconds()))] : @"";
    NSString *name = m->phase == IDLE ? @"Mini32" :
        (m->profile == PROFILE_SHENZHOU_900 ? @"神舟 大字" : label(profiles[m->profile].name));
    NSString *device = name;
    if (m->phase == TV_ONLY) name = @"海信";
    NSString *layout = m->mirrored ? @"同屏" : (m->host.vendor ? @"扩展" : @"无头");
    if (m->phase == IDLE)
        icon.button.title = m->diagnostic[0] ? @"Mini32 · 已停止" : name;
    else if (m->phase == LIVE)
        icon.button.title = m->host.vendor ? [name stringByAppendingFormat:@" %@", layout] : name;
    else
        icon.button.title = [NSString stringWithFormat:@"%@ %@%@", name, label(phaseName(m->phase)), counter];
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    statusLine.title = [NSString stringWithFormat:@"%@  ·  %@%@  ·  v%@", name, label(phaseName(m->phase)), counter, version];
    Snapshot *v = &m->view;
    hotplug.state = m->hotplug ? NSControlStateValueOn : NSControlStateValueOff;
    coexist.enabled = canToggleCoexist(m);
    coexist.state = m->host.vendor ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL layoutOK = canChooseLayout(m);
    layoutMirror.enabled = layoutExtend.enabled = layoutOK;
    layoutMirror.state = m->wantMirror ? NSControlStateValueOn : NSControlStateValueOff;
    layoutExtend.state = m->wantMirror ? NSControlStateValueOff : NSControlStateValueOn;
    reason.title = m->phase == TV_ONLY ?
        [NSString stringWithFormat:@"电视使用自身分辨率 · 拔线后恢复%@", device] : label(m->note);
    if (m->phase == TRIAL || m->phase == LIVE)
        statusLine.title = [NSString stringWithFormat:@"%@ %@ · %@%@ · v%@", name, layout,
                            label(phaseName(m->phase)), counter, version];
    copyFailure.hidden = !m->diagnostic[0];
    copyFailure.toolTip = m->diagnostic[0] ? label(m->diagnostic) : nil;
    if (m->phase == STABILIZING && m->stableSamples) {
        int elapsed = (int)(m->lastSample - m->stableSince);
        reason.title = [NSString stringWithFormat:@"主屏模式一致 %d / %d 秒 · 可随时停止",
                        elapsed, HOST_STABLE_SEC];
    }
    BOOL waitingForHDMI = m->phase == UNPLUG_WAIT || m->phase == REPLUG_WAIT;
    if (waitingForHDMI && m->stableSamples) {
        int elapsed = (int)(m->lastSample - m->stableSince);
        reason.title = [NSString stringWithFormat:@"%@ · 已稳定 %d / %d 秒 · 可点停止",
                        m->phase == UNPLUG_WAIT ? @"海信已离线" : @"海信已接回",
                        elapsed, HOST_STABLE_SEC];
    }
    BOOL blocked = m->phase == IDLE && !canCreate(v, m->host) && !m->restore;
    coexist.title = blocked && m->host.vendor ?
        @"共存模式 · 请检查原主屏，换屏后需取消再勾选" :
        @"共存模式 · 海信在线时可选档";
    if (blocked && !m->diagnostic[0] && !coexist.enabled)
        reason.title = @"已禁用 · 请检查屏幕数量、活动状态和镜像";
    for (unsigned i = 0; i < PROFILE_COUNT; ++i) {
        choices[i].enabled = canSelect(m, (ProfileID)i);
        choices[i].state = (m->owned || m->change.saved || m->phase == DIRECT) && m->profile == i ? NSControlStateValueOn : NSControlStateValueOff;
        NSString *title = choiceTitles[i];
        if (m->host.hisense && m->io.setLayout) {
            if (m->wantMirror)
                title = [title stringByAppendingString:@" · 同屏镜像源"];
            else if (i == PROFILE_SHENZHOU || i == PROFILE_SHENZHOU_900)
                title = [title stringByAppendingString:@" · 虚拟主屏"];
            else
                title = [title stringByAppendingString:@" · 海信为主"];
        } else if (directOnly(m->host, (ProfileID)i)) {
            if (exactSize(m->host, (ProfileID)i) && exactRate(m->host))
                title = [title stringByAppendingString:@" · 直用主屏"];
            else if (m->host.hisense)
                title = [title stringByAppendingString:@" · 临时切换海信"];
            else
                title = [title stringByAppendingString:@" · 主屏不匹配"];
        }
        if (![choices[i].title isEqualToString:title]) choices[i].title = title;
    }
    topology.title = v->ok ? [NSString stringWithFormat:@"在线 %u  ·  逻辑尺寸 / 像素 / 刷新率%@", v->n, v->n > 4 ? @"（前四块）" : @""] : @"读取显示列表失败";
    for (unsigned i=0; i<4; ++i) {
        rows[i].hidden = !v->ok || i >= v->n;
        if (v->ok && i < v->n) {
            char text[256];
            formatScreen(v->list[i], text, sizeof text);
            rows[i].title = v->list[i].id == m->owned && m->owned ?
                [@"Mini32  " stringByAppendingString:label(text)] : label(text);
        }
    }
    keep.hidden = m->phase != TRIAL && m->phase != MODE_TRIAL;
    keep.enabled = !keep.hidden && m->problemSince < 0;
    keep.title = m->phase == MODE_TRIAL ? @"保留主屏分辨率（本次）" :
                 (m->mirrored ? @"保留同屏" : @"保留当前虚拟屏");
    if (m->takeover) stop.title = @"停止本次 HDMI 接管";
    else if (m->change.saved) stop.title = @"恢复原分辨率并停止";
    else if (m->phase == TV_ONLY) stop.title = @"停止接管（保留海信当前分辨率）";
    else if (m->phase == DIRECT) stop.title = @"退出直用（保留原主屏）";
    else if (m->phase == STABILIZING || m->phase == SWITCHING) stop.title = @"停止切换并关闭恢复";
    else stop.title = @"停止虚拟屏并关闭恢复";
    stop.enabled = m->phase != IDLE || m->restore;
    toggle.state = m->restore ? NSControlStateValueOn :
                   (m->resumeRestore ? NSControlStateValueMixed : NSControlStateValueOff);
    toggle.enabled = canToggleRestore(m);
    if (transientPhase(m->phase) && !activity) {
        activity = [NSProcessInfo.processInfo
            beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                              reason:@"Mini32 display transition"];
    } else if (!transientPhase(m->phase) && activity) {
        [NSProcessInfo.processInfo endActivity:activity];
        activity = nil;
    }
}
- (void)event:(Event)e {
    act(&state, e, seconds());
    [self render];
}
- (void)choose:(NSMenuItem *)sender {
    selectProfile(&state, (ProfileID)sender.tag, seconds());
    [self render];
}
- (void)keep:(id)sender { (void)sender; [self event:KEEP]; }
- (void)stop:(id)sender { (void)sender; [self event:STOP]; }
- (void)toggle:(id)sender { (void)sender; [self event:TOGGLE]; }
- (void)hotplugClicked:(id)sender { (void)sender; [self event:HOTPLUG]; }
- (void)coexistClicked:(id)sender { (void)sender; [self event:COEXIST]; }
- (void)layoutMirrorClicked:(id)sender {
    (void)sender;
    chooseLayout(&state, true, seconds());
    [self render];
}
- (void)layoutExtendClicked:(id)sender {
    (void)sender;
    chooseLayout(&state, false, seconds());
    [self render];
}
- (void)quit:(id)sender { [NSApp terminate:sender]; }
- (void)tick:(NSTimer *)timer { (void)timer; [self event:TICK]; }
- (void)screensDidWake:(NSNotification *)note { (void)note; [self event:TICK]; }
// Keep menu construction independent of the status bar and the display backend.
- (NSMenu *)buildMenu {
    menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    statusLine = [self item:@"" action:NULL];
    reason = [self item:@"" action:NULL];
    keep = [self item:@"保留当前虚拟屏" action:@selector(keep:)];
    stop = [self item:@"停止虚拟屏并关闭恢复" action:@selector(stop:)];
    copyFailure = [self item:@"复制上次失败诊断" action:@selector(copyDiagnostic:)];
    [menu addItem:NSMenuItem.separatorItem];
    coexist = [self item:@"共存模式 · 海信在线时可选档" action:@selector(coexistClicked:)];
    coexist.toolTip = @"勾选后才能在海信仍连接时建虚拟屏。神舟=虚拟主屏；iPad/华为=海信为主。";
    layoutMirror = [self item:@"海信布局 · 同屏（两边同一桌面）" action:@selector(layoutMirrorClicked:)];
    layoutMirror.toolTip = @"电视与远程看同一桌面，远程鼠标可到电视。电视前的人也能看见操作。失败即停。";
    layoutExtend = [self item:@"海信布局 · 扩展（两块桌面）" action:@selector(layoutExtendClicked:)];
    layoutExtend.toolTip = @"默认。两块独立桌面；远程需另选屏幕才能操控副屏。神舟：虚拟为主；iPad/华为：海信为主。失败即停。";
    hotplug = [self item:@"HDMI 热插拔自动接管（三台设备）" action:@selector(hotplugClicked:)];
    hotplug.toolTip = @"拔线后继续用当前虚拟屏；接回时：华为/iPad→直用海信；神舟→保留虚拟主屏并按布局安排海信。";
    [self item:@"选档 · 同时最多一块虚拟屏" action:NULL];
    // Each size is a direct action. No disabled parent can hide a valid choice.
    [self addDevice:PROFILE_IPAD large:PROFILE_IPAD_900];
    [self addDevice:PROFILE_HUAWEI large:PROFILE_HUAWEI_1064];
    [self addDevice:PROFILE_SHENZHOU large:PROFILE_SHENZHOU_900];
    [self item:@"换档可能断连 · 请留现场接屏退路" action:NULL];
    [menu addItem:NSMenuItem.separatorItem];
    topology = [self item:@"" action:NULL];
    for (unsigned i=0; i<4; ++i) rows[i] = [self item:@"" action:NULL];
    [menu addItem:NSMenuItem.separatorItem];
    loginItem = [self item:@"" action:@selector(loginClicked:)];
    loginError = [self item:@"" action:NULL];
    loginError.hidden = YES;
    loginSteps = [self item:@"手动添加 · 在「登录时打开」下点 ＋ 选择 Mini32.app" action:NULL];
    revealApp = [self item:@"在访达中显示当前 Mini32.app" action:@selector(showApplication:)];
    revealApp.toolTip = NSBundle.mainBundle.bundlePath;
    loginSettings = [self item:@"打开系统登录项设置…" action:@selector(showLoginSettings:)];
    toggle = [self item:@"启动 Mini32 时恢复上次保留的虚拟屏" action:@selector(toggle:)];
    toggle.toolTip = @"启动后有 15 秒可取消。仅恢复已保留的虚拟屏，不会自动切换海信分辨率。";
    [menu addItem:NSMenuItem.separatorItem];
    [self item:@"退出并还原本次显示（保留偏好）" action:@selector(quit:)];
    return menu;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    icon = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    [self buildMenu];
    menu.delegate = self;
    [self refreshLoginItem];
    [self event:OPEN];
    icon.menu = menu;
    CGDisplayRegisterReconfigurationCallback(displayReconfigured, (__bridge void *)self);
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(screensDidWake:)
                                                           name:NSWorkspaceScreensDidWakeNotification
                                                         object:nil];
    NSTimer *timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    CGDisplayRemoveReconfigurationCallback(displayReconfigured, (__bridge void *)self);
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self
                                                              name:NSWorkspaceScreensDidWakeNotification
                                                            object:nil];
    act(&state, QUIT, seconds());
    [self endActivity];
}
@end
static dispatch_source_t installSignal(int sig, dispatch_block_t handler) {
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)sig, 0, dispatch_get_main_queue());
    if (src) {
        dispatch_source_set_event_handler(src, handler);
        dispatch_resume(src);
    }
    return src;
}
int macEntry(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1],"--inspect")) {
            Snapshot v = scan();
            if (!v.ok) { fputs("读取失败\n",stderr); return 1; }
            Mini probe = {.phase=IDLE, .view=v};
            printf("在线 %u | %s\n", v.n, allowed(v) ? "可试用无头模式" :
                   (canToggleCoexist(&probe) ? "无头模式已拦截，可手动勾选共存模式" : "已拦截"));
            for (unsigned i=0; i<v.n; ++i) {
                char line[256];
                Screen s = v.list[i];
                formatScreen(s, line, sizeof line);
                printf("%s  vendor=%08x model=%08x\n", line, s.vendor, s.model);
                if (s.hisense && canCreate(&v, s)) {
                    puts("海信已识别 · 共存选神舟将建虚拟主屏（默认扩展，可选同屏）");
                    ProfileID ids[] = {PROFILE_SHENZHOU, PROFILE_SHENZHOU_900};
                    for (unsigned j=0; j<2; ++j) {
                        CGDisplayModeRef mode = findMode(s, ids[j]);
                        if (!mode) printf("海信 · %s · 未找到匹配的 2 倍 HiDPI、60 Hz 模式\n", profiles[ids[j]].name);
                        else {
                            formatScreen(withMode(s, mode), line, sizeof line);
                            printf("海信 · %s · 候选模式 %s\n", profiles[ids[j]].name, line);
                            CGDisplayModeRelease(mode);
                        }
                    }
                }
            }
            return 0;
        }
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Mini32"];
        if (argc == 2 && !strcmp(argv[1], "--stop")) {
            if (![NSFileManager.defaultManager fileExistsAtPath:dir]) {
                fputs("Mini32 未在运行，已清除启动恢复标记\n", stdout);
                return 0;
            }
            return stopInDirectory(dir, "/Mini32", kill);
        }
        bool safe = argc == 2 && !strcmp(argv[1],"--safe");
        if (argc > 1 && !safe && strncmp(argv[1], "-psn_", 5)) return 2;
        if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                    attributes:nil error:NULL]) return 1;
        NSString *path = [dir stringByAppendingPathComponent:@"owner.lock"];
        int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0) {
            if (fd >= 0) close(fd);
            fputs("Mini32 已在运行或无法获得锁\n",stderr);
            return 1;
        }
        if (!writeOwnerPID(fd, getpid())) {
            close(fd);
            fputs("无法写入运行锁 PID\n", stderr);
            return 1;
        }
        flagPath = [dir stringByAppendingPathComponent:@"restore-v1"];
        if (safe && !save(false, PROFILE_HUAWEI, (Screen){0}, false)) return 1;
        state.io = (Backend){scan,create,drop,save,changeMode,restoreMode,saveHotplug,setLayout,undoLayout};
        state.hotplug = !safe && [NSUserDefaults.standardUserDefaults boolForKey:hotplugKey];
        state.restore = !safe && loadProfile(&state.profile, &state.host, &state.mirrored);
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Controller *delegate = [Controller new];
        app.delegate = delegate;
        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        signal(SIGUSR1, SIG_IGN);
        dispatch_block_t terminateCleanly = ^(void) {
            act(&state, QUIT, seconds());
            [delegate endActivity];
            [NSApp terminate:nil];
        };
        termSource = installSignal(SIGTERM, terminateCleanly);
        intSource = installSignal(SIGINT, terminateCleanly);
        usr1Source = installSignal(SIGUSR1, ^(void) {
            [delegate event:STOP];
        });
        [app run];
        if (termSource) dispatch_source_cancel(termSource);
        if (intSource) dispatch_source_cancel(intSource);
        if (usr1Source) dispatch_source_cancel(usr1Source);
        close(fd);
        return 0;
    }
}
