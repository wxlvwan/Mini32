// White-box AppKit test. Use the production menu and handler without macEntry,
// NSApplication, the status bar, system preferences or a real display backend.
#include "display-stub.h"

typedef struct { CGDirectDisplayID id; int32_t x, y; } StubOriginOp;
typedef struct { CGDirectDisplayID id, master; } StubMirrorOp;
static bool stubMirrorPair, stubVirtualMainPair, stubReverseMirror;
static Screen narrowIpadMode = {.modeID=9, .w=1296, .h=900, .pw=2592, .ph=1800, .hz=60};
static int stubCfgToken, stubCfgBegins, stubCfgCompletes, stubCfgCancels;
static unsigned stubOriginCount, stubMirrorCount;
static StubOriginOp stubOrigins[8];
static StubMirrorOp stubMirrors[8];

static CGError layoutOnlineStub(uint32_t max, CGDirectDisplayID *ids, uint32_t *n) {
    if (!stubMirrorPair && !stubVirtualMainPair && !stubReverseMirror) return onlineStub(max, ids, n);
    assert(max >= 2);
    ids[0] = 3;
    ids[1] = 45;
    *n = 2;
    return kCGErrorSuccess;
}
static CGError beginConfigStub(CGDisplayConfigRef *cfg) {
    assert(cfg != NULL);
    *cfg = (CGDisplayConfigRef)(void *)&stubCfgToken;
    stubOriginCount = stubMirrorCount = 0;
    ++stubCfgBegins;
    return kCGErrorSuccess;
}
static CGError configMirrorStub(CGDisplayConfigRef cfg, CGDirectDisplayID did, CGDirectDisplayID master) {
    assert(cfg == (CGDisplayConfigRef)(void *)&stubCfgToken && stubMirrorCount < 8);
    stubMirrors[stubMirrorCount++] = (StubMirrorOp){.id=did, .master=master};
    return kCGErrorSuccess;
}
static CGError configOriginStub(CGDisplayConfigRef cfg, CGDirectDisplayID did, int32_t x, int32_t y) {
    assert(cfg == (CGDisplayConfigRef)(void *)&stubCfgToken && stubOriginCount < 8);
    stubOrigins[stubOriginCount++] = (StubOriginOp){.id=did, .x=x, .y=y};
    return kCGErrorSuccess;
}
static CGError cancelConfigStub(CGDisplayConfigRef cfg) {
    assert(cfg == (CGDisplayConfigRef)(void *)&stubCfgToken);
    ++stubCfgCancels;
    return kCGErrorSuccess;
}
static CGError completeConfigStub(CGDisplayConfigRef cfg, CGConfigureOption option) {
    assert(cfg == (CGDisplayConfigRef)(void *)&stubCfgToken && option == kCGConfigureForAppOnly);
    ++stubCfgCompletes;
    return kCGErrorSuccess;
}
#undef CGGetOnlineDisplayList
#define CGGetOnlineDisplayList layoutOnlineStub
#undef CGDisplayVendorNumber
#define CGDisplayVendorNumber(d) ((d) == 45 ? (uint32_t)MINI_VENDOR : 0x20a3u)
#undef CGDisplayModelNumber
#define CGDisplayModelNumber(d) ((d) == 45 ? 0x3215u : (uint32_t)(moved ? 48 : 47))
#undef CGDisplayIsInMirrorSet
#define CGDisplayIsInMirrorSet(d) ((void)(d), (stubMirrorPair || stubReverseMirror))
#undef CGDisplayIsMain
#define CGDisplayIsMain(d) (stubReverseMirror ? ((d) == 3) : ((stubMirrorPair || stubVirtualMainPair) ? ((d) == 45) : true))
#undef CGDisplayMirrorsDisplay
#define CGDisplayMirrorsDisplay(d) (stubMirrorPair && (d) == 3 ? 45u : 0u)
#undef CGDisplayIsActive
#define CGDisplayIsActive(d) (stubReverseMirror ? ((d) == 3) : !(stubMirrorPair && (d) == 3))
#undef CGDisplayCopyDisplayMode
#define CGDisplayCopyDisplayMode(d) \
    retainStub((stubMirrorPair || ((d) == 45 && stubVirtualMainPair)) ? &narrowIpadMode : currentMode)
#define CGBeginDisplayConfiguration beginConfigStub
#define CGConfigureDisplayMirrorOfDisplay configMirrorStub
#define CGConfigureDisplayOrigin configOriginStub
#define CGCancelDisplayConfiguration cancelConfigStub
#define CGCompleteDisplayConfiguration completeConfigStub

#import "../src/mac.m"
#include <assert.h>

static bool hotplugPref, disconnected, presentPair, presentVirtualMain, layoutHeld;
static unsigned layouts, undolayouts;
static bool testHotplugPref(bool on) { hotplugPref = on; return true; }
static ProfileID held = PROFILE_COUNT;
static Snapshot testScan(void) {
    Snapshot frame = scan();
    if (disconnected) {
        if (held == PROFILE_COUNT) {
            frame.list[0] = (Screen){.id=88,.vendor=0x756e6b6e,.model=0x76697274,.main=true,
                .active=true,.w=1920,.h=1080,.pw=1920,.ph=1080,.hz=60};
        } else {
            const Profile *profile = &profiles[held];
            frame.list[0] = (Screen){.id=40+held,.main=true,.active=true,.hz=60,
                .w=profile->w,.h=profile->h,.pw=profile->w*2,.ph=profile->h*2};
        }
        return frame;
    }
    if (held == PROFILE_COUNT) return frame;
    const Profile *p = &profiles[held];
    if (presentPair) {
        frame.list[0].main = frame.list[0].active = false;
        frame.list[0].mirror = true;
        frame.list[0].mirrorOf = 40 + held;
        frame.list[1] = (Screen){.id=40+held, .main=true, .active=true, .mirror=true,
                                .w=p->w, .h=p->h, .pw=p->w*2, .ph=p->h*2, .hz=60};
    } else if (presentVirtualMain) {
        frame.list[0].main = false;
        frame.list[0].active = true;
        frame.list[0].mirror = false;
        frame.list[0].mirrorOf = 0;
        frame.list[1] = (Screen){.id=40+held, .main=true, .active=true,
                                .w=p->w, .h=p->h, .pw=p->w*2, .ph=p->h*2, .hz=60};
    } else {
        frame.list[0].main = frame.list[0].active = true;
        frame.list[0].mirror = false;
        frame.list[0].mirrorOf = 0;
        frame.list[1] = (Screen){.id=40+held, .main=false, .active=true,
                                .w=p->w, .h=p->h, .pw=p->w*2, .ph=p->h*2, .hz=60};
    }
    frame.n = 2;
    return frame;
}
static uint32_t testCreate(ProfileID id, Screen host, const char **error) {
    (void)error;
    assert(held == PROFILE_COUNT && currentMode == &panel);
    if (disconnected) {
        assert(!host.vendor);
    } else {
        assert(host.id == 3);
    }
    held = id;
    presentPair = false;
    presentVirtualMain = false;
    return 40 + id;
}
static void testDrop(void) {
    assert(held != PROFILE_COUNT);
    assert(!layoutHeld);
    held = PROFILE_COUNT;
    presentPair = false;
}
static const char *testSetLayout(Screen host, uint32_t owned, bool mirror, bool virtualMain) {
    assert(held != PROFILE_COUNT && host.id == 3 && owned == 40u + (unsigned)held);
    ++layouts;
    presentPair = mirror;
    presentVirtualMain = !mirror && virtualMain;
    layoutHeld = true;
    return NULL;
}
static const char *testUndoLayout(Screen host, uint32_t owned) {
    (void)host;
    (void)owned;
    if (!layoutHeld) return NULL;
    ++undolayouts;
    layoutHeld = false;
    presentPair = false;
    presentVirtualMain = false;
    return NULL;
}
static bool testSave(bool on, ProfileID id, Screen host, bool mirror) {
    (void)id; (void)host; (void)mirror;
    assert(!on);
    return true;
}

static void testModeBackend(void) {
    Snapshot v = scan();
    Screen host = v.list[0];
    assert(host.hisense && host.modeID == 1);
    ModeChange change = {0};
    noGUI = true;
    assert(changeMode(host, PROFILE_SHENZHOU_900, &change));
    noGUI = false;
    interlaced = true;
    assert(changeMode(host, PROFILE_SHENZHOU_900, &change));
    interlaced = false;
    assert(!change.saved && !writes && !retained);
    queries = 0;
    onlyExpanded = true;
    assert(!changeMode(host, PROFILE_SHENZHOU_900, &change));
    assert(queries == 2 && currentMode == &largeMode && retained == 1);
    onlyExpanded = false;
    assert(!restoreMode(host, &change, false) && !retained && currentMode == &panel);

    // Without setLayout the Hisense path still uses temporary mode writes.
    for (int fault = 0; fault < 5; fault++) {
        Mini m = {.io={testScan,testCreate,testDrop,testSave,changeMode,restoreMode,testHotplugPref,NULL,NULL}};
        writes = 0;
        reject = fault == 0;
        partial = fault == 1;
        badRead = fault == 2;
        act(&m, OPEN, 0);
        act(&m, COEXIST, 0);
        selectProfile(&m, PROFILE_SHENZHOU_900, 0);
        for (int i=1; i<=4; ++i) act(&m, TICK, i);
        if (fault >= 3) {
            assert(m.phase == MODE_TRIAL && currentMode == &largeMode && retained == 1);
            moved = fault == 3;
            act(&m, KEEP, 49); // A click at the deadline may not keep the mode.
        }
        assert(m.phase == IDLE && m.diagnostic[0] && !m.change.saved && !retained);
        assert(currentMode == (moved ? &largeMode : &panel));
        assert(writes == (reject || moved ? 1 : 2));
        moved = reject = partial = badRead = false;
        currentMode = &panel;
    }
    writes = 0;
    puts("PASS macOS mode backend with fake CoreGraphics: list, 2x selection, error, rollback, no leaks");
}
static pid_t sentPID;
static int sentSig, signalCalls;
static int recordSignal(pid_t pid, int sig) {
    sentPID = pid;
    sentSig = sig;
    ++signalCalls;
    return 0;
}
static void testStopInDirectory(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"mini32-stop-test-%@", NSUUID.UUID.UUIDString]];
    assert([fm createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *restoreFile = [tmpDir stringByAppendingPathComponent:@"restore-v1"];
    assert([[@"huawei\n" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:restoreFile atomically:YES]);
    assert([fm fileExistsAtPath:restoreFile]);
    signalCalls = 0;
    assert(stopInDirectory(tmpDir, "/Mini32", recordSignal) == 0);
    assert(signalCalls == 0 && ![fm fileExistsAtPath:restoreFile]);

    NSString *lockFile = [tmpDir stringByAppendingPathComponent:@"owner.lock"];
    int lockFd = open(lockFile.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    assert(lockFd >= 0 && flock(lockFd, LOCK_EX | LOCK_NB) == 0);
    assert(stopInDirectory(tmpDir, "/Mini32", recordSignal) == 1);
    assert(signalCalls == 0);

    assert(writeOwnerPID(lockFd, getpid()));
    assert(stopInDirectory(tmpDir, "/Mini32", recordSignal) == 1);
    assert(signalCalls == 0);

    NSString *selfSuffix = [@"/" stringByAppendingString:NSProcessInfo.processInfo.processName];
    assert([selfSuffix isEqualToString:@"/menu-test"] || [selfSuffix isEqualToString:@"/menu-test-sanitized"]);
    assert(stopInDirectory(tmpDir, selfSuffix.UTF8String, recordSignal) == 0);
    assert(signalCalls == 1 && sentPID == getpid() && sentSig == SIGUSR1);

    close(lockFd);
    assert([fm removeItemAtPath:tmpDir error:NULL]);
    puts("PASS isolated --stop & owner.lock PID guard: stale restore cleanup, legacy empty lock, suffix check, SIGUSR1");
}
@interface FakeVirtualDisplay : NSObject <MDisplay> {
@public
    unsigned int _fakeID;
}
@end
@implementation FakeVirtualDisplay
- (instancetype)initWithDescriptor:(id)desc { (void)desc; return [super init]; }
- (BOOL)applySettings:(id)settings { (void)settings; return YES; }
- (unsigned int)displayID { return _fakeID; }
@end
static void testLayoutBackend(void) {
    Snapshot single = scan();
    Screen host = single.list[0];
    assert(host.id == 3 && host.hisense && host.w == 1920 && host.h == 1080);
    FakeVirtualDisplay *fake = [FakeVirtualDisplay new];
    fake->_fakeID = 45;
    retainedScreen = fake;

    // When Hisense is mirrored to narrow iPad 大字 (tv.w == 1296, tv.mirror == true),
    // setLayout and undoLayout must place the side screen at host.w (1920), not 1296.
    stubMirrorPair = true;
    Snapshot mirrored = scan();
    assert(mirrored.ok && mirrored.n == 2);
    assert(mirrored.list[0].id == 3 && mirrored.list[0].mirror && mirrored.list[0].w == 1296);
    assert(mirrored.list[1].id == 45 && mirrored.list[1].mirror && mirrored.list[1].w == 1296);

    stubCfgBegins = stubCfgCompletes = stubCfgCancels = 0;
    assert(!setLayout(host, 45, false, false));
    assert(stubCfgBegins == 1 && stubCfgCompletes == 1 && stubCfgCancels == 0 && !retained);
    assert(stubMirrorCount == 1 && stubMirrors[0].id == 3 && stubMirrors[0].master == kCGNullDirectDisplay);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 3 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 45 && stubOrigins[1].x == 1920 && stubOrigins[1].y == 0);

    assert(!undoLayout(host, 45));
    assert(stubCfgBegins == 2 && stubCfgCompletes == 2 && stubCfgCancels == 0 && !retained);
    assert(stubMirrorCount == 1 && stubMirrors[0].id == 3 && stubMirrors[0].master == kCGNullDirectDisplay);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 3 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 45 && stubOrigins[1].x == 1920 && stubOrigins[1].y == 0);

    stubMirrorPair = false;
    stubVirtualMainPair = true;
    assert(!setLayout(host, 45, false, true));
    assert(stubCfgBegins == 3 && stubCfgCompletes == 3 && !retained);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 45 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 3 && stubOrigins[1].x == 1296 && stubOrigins[1].y == 0);

    assert(!undoLayout(host, 45));
    assert(stubCfgBegins == 4 && stubCfgCompletes == 4 && !retained);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 3 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 45 && stubOrigins[1].x == 1920 && stubOrigins[1].y == 0);

    stubVirtualMainPair = false;

    // Hardware reverse mirror omitting own.mirrorOf (0): own.mirror=true, own.mirrorOf=0,
    // own.active=false, tv.mirror=true, tv.active=true. Must unbind owned (45), never source tv (3).
    stubReverseMirror = true;
    Snapshot rev = scan();
    assert(rev.ok && rev.n == 2);
    assert(rev.list[0].id == 3 && rev.list[0].mirror && !rev.list[0].mirrorOf && rev.list[0].active);
    assert(rev.list[1].id == 45 && rev.list[1].mirror && !rev.list[1].mirrorOf && !rev.list[1].active);

    assert(!setLayout(host, 45, true, false));
    assert(stubCfgBegins == 5 && stubCfgCompletes == 5 && stubCfgCancels == 0 && !retained);
    assert(stubMirrorCount == 2);
    assert(stubMirrors[0].id == 45 && stubMirrors[0].master == kCGNullDirectDisplay);
    assert(stubMirrors[1].id == 3 && stubMirrors[1].master == 45);

    assert(!setLayout(host, 45, false, false));
    assert(stubCfgBegins == 6 && stubCfgCompletes == 6 && stubCfgCancels == 0 && !retained);
    assert(stubMirrorCount == 1);
    assert(stubMirrors[0].id == 45 && stubMirrors[0].master == kCGNullDirectDisplay);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 3 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 45 && stubOrigins[1].x == 1920 && stubOrigins[1].y == 0);

    assert(!undoLayout(host, 45));
    assert(stubCfgBegins == 7 && stubCfgCompletes == 7 && stubCfgCancels == 0 && !retained);
    assert(stubMirrorCount == 1);
    assert(stubMirrors[0].id == 45 && stubMirrors[0].master == kCGNullDirectDisplay);
    assert(stubOriginCount == 2);
    assert(stubOrigins[0].id == 3 && stubOrigins[0].x == 0 && stubOrigins[0].y == 0);
    assert(stubOrigins[1].id == 45 && stubOrigins[1].x == 1920 && stubOrigins[1].y == 0);

    stubReverseMirror = false;
    retainedScreen = nil;
    puts("PASS macOS layout backend: narrow mirror host.w=1920 & unlinked reverse-mirror unbind guard");
}
int main(void) {
    @autoreleasepool {
        testModeBackend();
        testStopInDirectory();
        testLayoutBackend();
        assert(!transientPhase(IDLE) && !transientPhase(LIVE) && !transientPhase(DIRECT) && !transientPhase(TV_ONLY));
        assert(transientPhase(COUNTDOWN) && transientPhase(STABILIZING) && transientPhase(SWITCHING) &&
               transientPhase(CHECKING) && transientPhase(TRIAL) && transientPhase(MODE_CHECK) &&
               transientPhase(MODE_TRIAL) && transientPhase(UNPLUG_WAIT) && transientPhase(REPLUG_WAIT));
        state = (Mini){.io={testScan,testCreate,testDrop,testSave,changeMode,restoreMode,testHotplugPref,testSetLayout,testUndoLayout}};
        Controller *controller = [Controller new];
        NSMenu *menu = [controller buildMenu];
        assert(!menu.autoenablesItems);
        NSMenuItem *layoutSame = nil, *layoutSide = nil, *coexistRow = nil;
        for (NSMenuItem *row in menu.itemArray) {
            if (row.action == @selector(layoutMirrorClicked:)) layoutSame = row;
            if (row.action == @selector(layoutExtendClicked:)) layoutSide = row;
            if (row.action == @selector(coexistClicked:)) coexistRow = row;
        }
        assert(coexistRow && layoutSame && layoutSide && [layoutSame.title containsString:@"同屏"]);
        assert([layoutSide.title containsString:@"扩展"]);
        NSMenuItem *rows[PROFILE_COUNT] = {nil};
        const ProfileID order[] = {PROFILE_IPAD, PROFILE_IPAD_900, PROFILE_HUAWEI,
                                   PROFILE_HUAWEI_1064, PROFILE_SHENZHOU, PROFILE_SHENZHOU_900};
        NSString *expected[] = {@"iPad 标准   1584×1100", @"iPad 大字   1296×900",
                                @"华为 标准   1920×1280", @"华为 大字   1596×1064",
                                @"神舟 标准   1920×1080", @"神舟 大字   1600×900"};
        NSString *pixels[] = {@"3168×2200", @"2592×1800", @"3840×2560",
                              @"3192×2128", @"3840×2160", @"3200×1800"};
        assert(sizeof order/sizeof *order == PROFILE_COUNT);
        unsigned count = 0;
        for (NSMenuItem *row in menu.itemArray) {
            if (row.action != @selector(choose:)) continue;
            assert(count < PROFILE_COUNT && row.tag == (NSInteger)order[count]);
            assert(!row.hidden && !row.submenu && row.target == controller);
            assert([row.title hasPrefix:expected[count]] && [row.title hasSuffix:@"HiDPI  ·  60 Hz"]);
            assert([row.toolTip containsString:pixels[count]]);
            if (count % 2) assert([row.toolTip containsString:(count == 1 ? @"22%" : @"20%")]);
            assert(!rows[row.tag]);
            rows[row.tag] = row;
            ++count;
        }
        assert(count == PROFILE_COUNT);
        [controller event:OPEN];
        assert(state.phase == IDLE && ![controller hasActivity]);
        assert([coexistRow.title containsString:@"海信在线时可选档"]);
        [controller render];
        assert([coexistRow.title containsString:@"海信在线时可选档"]);
        for (unsigned i=0; i<count; ++i) assert(!rows[i].enabled);
        assert(!layoutSame.enabled && !layoutSide.enabled);
        assert(!layoutSame.state && layoutSide.state); // default extend
        [controller coexistClicked:nil];
        assert(state.host.id == 3 && state.phase == IDLE && ![controller hasActivity]);
        assert([coexistRow.title containsString:@"海信在线时可选档"]);
        for (unsigned i=0; i<count; ++i) assert(rows[i].enabled);
        assert(layoutSame.enabled && layoutSide.enabled && layoutSide.state && !layoutSame.state);
        // A real time delay is unnecessary: inject the shared monotonic timestamps.
        assert([rows[PROFILE_SHENZHOU].title containsString:@"虚拟主屏"]);
        assert([rows[PROFILE_SHENZHOU_900].title containsString:@"虚拟主屏"]);
        assert([rows[PROFILE_HUAWEI].title containsString:@"海信为主"]);
        assert([rows[PROFILE_IPAD].title containsString:@"海信为主"]);
        [controller layoutMirrorClicked:nil];
        assert(state.wantMirror && layoutSame.state && !layoutSide.state);
        for (unsigned i=0; i<count; ++i) {
            assert([rows[i].title containsString:@"同屏镜像源"]);
            assert(![rows[i].title containsString:@"海信为主"]);
            assert(![rows[i].title containsString:@"虚拟主屏"]);
        }
        [controller layoutExtendClicked:nil];
        assert(!state.wantMirror && !layoutSame.state && layoutSide.state);
        assert([rows[PROFILE_SHENZHOU].title containsString:@"虚拟主屏"]);
        assert([rows[PROFILE_SHENZHOU_900].title containsString:@"虚拟主屏"]);
        assert([rows[PROFILE_HUAWEI].title containsString:@"海信为主"]);
        assert([rows[PROFILE_HUAWEI_1064].title containsString:@"海信为主"]);
        assert([rows[PROFILE_IPAD].title containsString:@"海信为主"]);
        assert([rows[PROFILE_IPAD_900].title containsString:@"海信为主"]);
        assert([layoutSame.title containsString:@"同一桌面"]);
        assert([layoutSide.title containsString:@"两块桌面"]);
        NSMenuItem *accept = nil;
        for (NSMenuItem *row in menu.itemArray) if (row.action == @selector(keep:)) accept = row;
        assert(accept && accept.hidden);
        NSMenuItem *cancel = nil;
        for (NSMenuItem *row in menu.itemArray) if (row.action == @selector(stop:)) cancel = row;
        assert(cancel && [menu indexOfItem:cancel] < [menu indexOfItem:rows[PROFILE_IPAD]]);
        const ProfileID path[] = {
            PROFILE_SHENZHOU, PROFILE_IPAD_900, PROFILE_IPAD, PROFILE_IPAD_900,
            PROFILE_SHENZHOU, PROFILE_HUAWEI, PROFILE_HUAWEI_1064, PROFILE_HUAWEI,
            PROFILE_SHENZHOU_900, PROFILE_SHENZHOU, PROFILE_SHENZHOU_900,
            PROFILE_HUAWEI_1064, PROFILE_IPAD_900
        };
        bool confirmed[PROFILE_COUNT] = {false};
        for (unsigned step=0; step<sizeof path/sizeof *path; ++step) {
            ProfileID id = path[step];
            assert(rows[id].enabled);
            [controller choose:rows[id]];
            if (state.phase == STABILIZING) {
                assert(cancel.enabled && [controller hasActivity]);
                assert([cancel.title containsString:@"停止切换"]);
                double start = state.stableSince;
                for (int i=1; i<=HOST_STABLE_SEC; ++i) {
                    for (unsigned j=0; j<count; ++j) assert(!rows[j].enabled);
                    act(&state, TICK, start + i);
                    [controller render];
                }
            }
            assert(held == id && (state.phase == CHECKING || state.phase == TRIAL || state.phase == LIVE));
            if (state.phase == CHECKING) {
                for (int i=0; i<SETTLE_SEC; ++i) {
                    act(&state, TICK, state.deadline - CHECK_SEC + i + 1);
                    [controller render];
                }
                [controller event:TICK];
            }
            if (state.phase == TRIAL || (!confirmed[id] && state.phase != LIVE)) {
                if (state.phase == CHECKING) [controller event:TICK];
                if (!confirmed[id] && state.phase == TRIAL) {
                    assert([accept.title isEqualToString:@"保留当前虚拟屏"] ||
                           [accept.title isEqualToString:@"保留同屏"]);
                    [controller keep:nil];
                }
            }
            assert(state.phase == LIVE && state.owned && ![controller hasActivity]);
            if (id == PROFILE_SHENZHOU || id == PROFILE_SHENZHOU_900)
                assert(presentVirtualMain && !presentPair && state.host.id == 3);
            else
                assert(!presentVirtualMain && state.host.id == 3 && !state.mirrored);
            confirmed[id] = true;
            for (unsigned i=0; i<count; ++i) {
                assert(rows[i].enabled == (i != id));
                assert((rows[i].state == NSControlStateValueOn) == (i == id));
            }
        }
        for (unsigned i=0; i<count; ++i) assert(confirmed[i]);
        [controller choose:rows[PROFILE_SHENZHOU]];
        assert(state.phase == STABILIZING && [controller hasActivity]);
        [controller stop:nil];
        assert(state.phase == IDLE && held == PROFILE_COUNT && !cancel.enabled && ![controller hasActivity]);
        [controller endActivity];
        assert(![controller hasActivity]);
        assert(![rows[PROFILE_SHENZHOU_900].title containsString:@"临时切换海信"]);
        for (unsigned i=0; i<count; ++i) assert(!rows[i].enabled);
        assert(writes == 0 && !retained && currentMode == &panel);
        NSMenuItem *cable = nil;
        for (NSMenuItem *row in menu.itemArray) if (row.action == @selector(hotplugClicked:)) cable = row;
        assert(cable && cable.enabled && [cable.title containsString:@"HDMI 热插拔自动接管"]);
        assert(!cable.state && !hotplugPref && !state.hotplug);
        [controller hotplugClicked:cable];
        assert(cable.state && hotplugPref && state.hotplug && state.phase == IDLE);
        [controller coexistClicked:nil];
        [controller choose:rows[PROFILE_SHENZHOU_900]];
        double now = state.stableSince;
        for (int n=1; n<=HOST_STABLE_SEC; n++) act(&state, TICK, now+n);
        [controller render];
        assert(state.phase == CHECKING && held == PROFILE_SHENZHOU_900 && state.host.id == 3);
        for (int n=1; n<=SETTLE_SEC; n++) act(&state, TICK, now+HOST_STABLE_SEC+n);
        [controller render];
        if (state.phase == TRIAL) [controller keep:nil];
        assert(state.phase == LIVE && presentVirtualMain && state.layoutApplied);
        int baselineWrites = writes;
        unsigned companionLayouts = layouts;
        disconnected = true;
        act(&state, TICK, now+20);
        [controller render];
        assert(state.phase == LIVE && held == PROFILE_SHENZHOU_900 && !state.host.vendor);
        assert(!layoutHeld && !presentVirtualMain && undolayouts >= 1);
        disconnected = false;
        act(&state, TICK, now+21);
        [controller render];
        assert((state.phase == CHECKING || state.phase == LIVE) &&
               state.host.id == 3 && held == PROFILE_SHENZHOU_900);
        assert(state.owned && state.layoutApplied && presentVirtualMain && !presentPair);
        assert(layouts == companionLayouts + 1);
        for (int n=22; n<=24; n++) act(&state,TICK,now+n);
        [controller render];
        assert(state.phase == LIVE && state.profile == PROFILE_SHENZHOU_900 &&
               state.host.id == 3 && state.owned && ![controller hasActivity]);
        assert(rows[PROFILE_SHENZHOU_900].state && !rows[PROFILE_SHENZHOU].state);
        assert(writes == baselineWrites && !retained && state.change.saved == false);
        disconnected = true;
        act(&state,TICK,now+25);
        [controller render];
        assert(state.phase == LIVE && held == PROFILE_SHENZHOU_900 && !state.host.vendor);
        [controller hotplugClicked:cable];
        assert(!state.hotplug && !cable.state && !hotplugPref && state.phase == LIVE);
        [controller stop:nil];
        assert(held == PROFILE_COUNT && !state.owned && !retained && state.phase == IDLE);
        puts("PASS HDMI menu: Shenzhou virtual main, Hisense side, detach keeps virtual, stop");
        disconnected = false;
        [controller event:TICK];
        assert([cable.title containsString:@"三台设备"]);
        [controller hotplugClicked:cable];
        [controller coexistClicked:nil];
        assert(canChooseLayout(&state));
        [controller layoutMirrorClicked:nil];
        assert(state.wantMirror && layoutSame.state && !layoutSide.state);
        unsigned layoutBaseline = layouts;
        [controller choose:rows[PROFILE_HUAWEI]];
        [controller event:TICK];
        assert(state.phase == TRIAL && state.mirrored && state.layoutApplied);
        assert(layouts == layoutBaseline + 1 && [accept.title isEqualToString:@"保留同屏"]);
        uint32_t initial = state.owned;
        double deadline = state.deadline;
        disconnected = true;
        [controller keep:nil]; // click queued before the HDMI cable was removed
        assert(state.phase == TRIAL && state.owned == initial && state.deadline == deadline);
        assert(!accept.hidden && accept.enabled && [accept.title isEqualToString:@"保留当前虚拟屏"]);
        [controller keep:nil];
        assert(state.phase == LIVE && state.owned == initial && !state.host.vendor);
        assert(!state.layoutApplied && undolayouts >= 1);
        disconnected = false;
        [controller event:TICK];
        assert(state.phase == REPLUG_WAIT && !state.owned && held == PROFILE_COUNT);
        now = state.stableSince;
        for (int i=1; i<=3; ++i) act(&state,TICK,now+i);
        [controller render];
        assert(state.phase == TV_ONLY && state.host.id == 3 && state.profile == PROFILE_HUAWEI && ![controller hasActivity]);
        assert(layoutSame.enabled && layoutSide.enabled);
        assert(accept.hidden && cancel.enabled && [cancel.title containsString:@"保留海信"]);
        assert([menu.itemArray[0].title containsString:@"直用海信"]);
        assert([menu.itemArray[1].title containsString:@"拔线后恢复华为"]);
        for (unsigned i=0; i<count; ++i) assert(rows[i].enabled && !rows[i].state);
        disconnected = true;
        for (int i=4; i<=8; ++i) act(&state,TICK,now+i);
        [controller render];
        assert(state.phase == LIVE && held == PROFILE_HUAWEI && rows[PROFILE_HUAWEI].state);
        assert(!state.restore && writes == baselineWrites && !retained);
        [controller stop:nil];
        assert(!state.owned && held == PROFILE_COUNT && ![controller hasActivity]);

        disconnected = false;
        [controller event:TICK];
        [controller coexistClicked:nil];
        [controller layoutExtendClicked:nil];
        assert(!state.wantMirror && layoutSide.state);
        [controller choose:rows[PROFILE_IPAD]];
        assert(state.phase == CHECKING && [controller hasActivity]);
        [controller endActivity];
        assert(![controller hasActivity]);
        [controller endActivity];
        assert(![controller hasActivity]);
        displayReconfigured(3, kCGDisplayBeginConfigurationFlag, (__bridge void *)controller);
        assert(state.phase == CHECKING && ![controller hasActivity]);
        displayReconfigured(3, kCGDisplayAddFlag, (__bridge void *)controller);
        assert(state.phase == TRIAL && !state.mirrored && [controller hasActivity]);
        assert([accept.title isEqualToString:@"保留当前虚拟屏"]);
        [controller keep:nil];
        assert(state.phase == LIVE && !state.mirrored && ![controller hasActivity]);
        [controller screensDidWake:nil];
        assert(state.phase == LIVE && ![controller hasActivity]);
        [controller stop:nil];
        assert(state.phase == IDLE && held == PROFILE_COUNT && ![controller hasActivity]);
        assert(layouts == undolayouts);
        puts("PASS App Nap activity lifecycle & displayReconfigured begin-flag filter");
        puts("PASS Hisense layout menu: default extend, optional mirror setLayout once, undo on detach/stop");
        puts("PASS Huawei menu: same display, new Keep label, TV-only status and automatic return");
        puts("PASS AppKit in-memory menu: 6 direct actions, #3 coexistence, stable wait, direct host, manual trial, stop");
    }
    return 0;
}
