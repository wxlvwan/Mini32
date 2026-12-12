#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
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
        s->mirror = CGDisplayIsInMirrorSet(did) || CGDisplayIsInHWMirrorSet(did);
        s->main = CGDisplayIsMain(did);
        s->active = CGDisplayIsActive(did);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(did);
        if (mode) {
            s->w = CGDisplayModeGetWidth(mode);
            s->h = CGDisplayModeGetHeight(mode);
            s->pw = CGDisplayModeGetPixelWidth(mode);
            s->ph = CGDisplayModeGetPixelHeight(mode);
            s->hz = CGDisplayModeGetRefreshRate(mode);
            CGDisplayModeRelease(mode);
        }
    }
    return v;
}
static void drop(void) { retainedScreen = nil; }
static uint32_t create(void) {
    if (retainedScreen) return 0;
    @try {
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

        id<MDescriptor> d = [[descriptor alloc] init];
        id<MSettings> cfg = [[settings alloc] init];
        id<MMode> option = [(id<MMode>)[mode alloc] initWithWidth:W height:H refreshRate:HZ];
        if (!d || !cfg || !option) return 0;
        d.name = @"Mini32 HiDPI";
        d.queue = dispatch_get_main_queue();
        d.maxPixelsWide = PW;
        d.maxPixelsHigh = PH;
        d.sizeInMillimeters = CGSizeMake(480, 320);
        d.vendorID = 0x4d32;
        d.productID = 0x3201;
        d.serialNum = 320001;
        if ([descriptor instancesRespondToSelector:@selector(setSerialNumber:)])
            d.serialNumber = 320001;
        // sRGB / D65
        d.whitePoint = CGPointMake(0.3127, 0.3290);
        d.redPrimary = CGPointMake(0.64, 0.33);
        d.greenPrimary = CGPointMake(0.30, 0.60);
        d.bluePrimary = CGPointMake(0.15, 0.06);
        cfg.hiDPI = 1;
        cfg.modes = @[option];
        if (!allowed(scan())) return 0;
        retainedScreen = [(id<MDisplay>)[display alloc] initWithDescriptor:d];
        if (!retainedScreen || ![retainedScreen applySettings:cfg]) return 0;
        return retainedScreen.displayID;
    } @catch (NSException *exception) {
        fprintf(stderr, "Mini32 private API: %s\n", exception.name.UTF8String);
        return 0;
    }
}
static bool save(bool on) {
    const char *p = flagPath.fileSystemRepresentation;
    if (!on) return unlink(p) == 0 || errno == ENOENT;
    int fd = open(p, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
    if (fd < 0) return false;
    close(fd);
    return true;
}
static double seconds(void) { return NSProcessInfo.processInfo.systemUptime; }
static NSString *label(const char *s) { return [NSString stringWithUTF8String:s]; }

@interface Controller : NSObject <NSApplicationDelegate> {
    NSStatusItem *icon;
    NSMenu *menu;
    NSMenuItem *statusLine, *reason, *topology, *rows[4], *start, *keep, *stop, *toggle;
}
@end

@implementation Controller
- (NSMenuItem *)item:(NSString *)title action:(SEL)action {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    it.target = self;
    it.enabled = action != NULL;
    [menu addItem:it];
    return it;
}
- (void)render {
    Mini *m = &state;
    bool timed = m->phase == COUNTDOWN || m->phase == CHECKING || m->phase == TRIAL;
    NSString *counter = timed ? [NSString stringWithFormat:@" %.0f s", MAX(0.0, m->deadline - seconds())] : @"";
    icon.button.title = timed ? [@"3∶2" stringByAppendingString:counter] :
                       (m->phase == LIVE ? @"3∶2 ●" : @"3∶2");
    statusLine.title = [NSString stringWithFormat:@"Mini32  ·  %@%@", label(phaseName(m->phase)), counter];
    reason.title = label(m->note);
    Snapshot *v = &m->view;
    topology.title = v->ok ? [NSString stringWithFormat:@"在线 %u  ·  逻辑尺寸 / 像素 / 刷新率%@", v->n, v->n > 4 ? @"（前四块）" : @""] : @"读取显示列表失败";
    for (unsigned i=0; i<4; ++i) {
        rows[i].hidden = !v->ok || i >= v->n;
        if (v->ok && i < v->n) {
            char text[256];
            formatScreen(v->list[i], text, sizeof text);
            rows[i].title = label(text);
        }
    }
    start.enabled = m->phase == IDLE && allowed(*v);
    start.title = m->phase == IDLE && !allowed(*v) ? @"暂不能创建 · 已有屏幕或状态不明" : @"创建并试用 45 秒";
    keep.enabled = m->phase == TRIAL && m->problemSince < 0;
    stop.enabled = m->phase != IDLE || m->restore;
    toggle.state = m->restore ? NSControlStateValueOn : NSControlStateValueOff;
    toggle.enabled = (m->phase == LIVE && m->problemSince < 0 && v->ok &&
                      v->n == 1 && exactRate(v->list[0])) || (m->phase == IDLE && m->restore);
}
- (void)event:(Event)e {
    act(&state, e, seconds());
    [self render];
}
- (void)start:(id)sender { (void)sender; [self event:START]; }
- (void)keep:(id)sender { (void)sender; [self event:KEEP]; }
- (void)stop:(id)sender { (void)sender; [self event:STOP]; }
- (void)toggle:(id)sender { (void)sender; [self event:TOGGLE]; }
- (void)quit:(id)sender { [NSApp terminate:sender]; }
- (void)tick:(NSTimer *)timer { (void)timer; [self event:TICK]; }
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    icon = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    statusLine = [self item:@"" action:NULL];
    reason = [self item:@"" action:NULL];
    [menu addItem:NSMenuItem.separatorItem];
    topology = [self item:@"" action:NULL];
    for (unsigned i=0; i<4; ++i) rows[i] = [self item:@"" action:NULL];
    [menu addItem:NSMenuItem.separatorItem];
    [self item:@"目标 1920×1280 HiDPI · 3840×2560 px · 60 Hz" action:NULL];
    [self item:@"可能短暂断连。先准备本地接屏退路" action:NULL];
    start = [self item:@"创建并试用 45 秒" action:@selector(start:)];
    keep = [self item:@"保留" action:@selector(keep:)];
    stop = [self item:@"停止并关闭恢复" action:@selector(stop:)];
    [menu addItem:NSMenuItem.separatorItem];
    toggle = [self item:@"每次启动应用时恢复（不添加登录项）" action:@selector(toggle:)];
    [self item:@"退出并释放本屏（保留偏好）" action:@selector(quit:)];
    icon.menu = menu;
    [self event:OPEN];
    NSTimer *timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    act(&state, QUIT, seconds());
}
@end
int macEntry(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1],"--inspect")) {
            Snapshot v = scan();
            if (!v.ok) { fputs("读取失败\n",stderr); return 1; }
            printf("在线 %u | %s\n", v.n, allowed(v) ? "可试用" : "已拦截");
            for (unsigned i=0; i<v.n; ++i) {
                char line[256];
                Screen s = v.list[i];
                formatScreen(s, line, sizeof line);
                printf("%s  vendor=%08x model=%08x\n", line, s.vendor, s.model);
            }
            return 0;
        }
        bool safe = argc == 2 && !strcmp(argv[1],"--safe");
        if (argc > 1 && !safe && strncmp(argv[1], "-psn_", 5)) return 2;
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Mini32"];
        if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                    attributes:nil error:NULL]) return 1;
        NSString *path = [dir stringByAppendingPathComponent:@"owner.lock"];
        int fd = open(path.fileSystemRepresentation, O_RDWR|O_CREAT|O_NOFOLLOW, 0600);
        if (fd < 0 || flock(fd, LOCK_EX|LOCK_NB) != 0) {
            fputs("Mini32 已在运行或无法获得锁\n",stderr);
            return 1;
        }
        flagPath = [dir stringByAppendingPathComponent:@"restore-v1"];
        if (safe && !save(false)) return 1;
        state.io = (Backend){scan,create,drop,save};
        state.restore = !safe && [NSFileManager.defaultManager fileExistsAtPath:flagPath];
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Controller *delegate = [Controller new];
        app.delegate = delegate;
        [app run];
        close(fd);
        return 0;
    }
}
