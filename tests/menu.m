// White-box AppKit test. Use the production menu and handler without macEntry,
// NSApplication, the status bar, system preferences or a real display backend.
#include "display-stub.h"
#import "../src/mac.m"
#include <assert.h>

static bool hotplugPref, disconnected;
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
    frame.list[0].main = frame.list[0].active = false;
    frame.list[0].mirror = true;
    frame.list[0].mirrorOf = 40 + held;
    frame.list[1] = (Screen){.id=40+held, .main=true, .active=true, .mirror=true,
                            .w=p->w, .h=p->h, .pw=p->w*2, .ph=p->h*2, .hz=60};
    frame.n = 2;
    return frame;
}
static uint32_t testCreate(ProfileID id, Screen host, const char **error) {
    (void)error;
    assert(held == PROFILE_COUNT && currentMode == &panel);
    if (disconnected) {
        assert(!host.vendor);
    } else {
        assert(host.id == 3 && id != PROFILE_SHENZHOU && id != PROFILE_SHENZHOU_900);
    }
    held = id;
    return 40 + id;
}
static void testDrop(void) { assert(held != PROFILE_COUNT); held = PROFILE_COUNT; }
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

    for (int fault = 0; fault < 5; fault++) {
        Mini m = {.io={testScan,testCreate,testDrop,testSave,changeMode,restoreMode,testHotplugPref}};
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
int main(void) {
    @autoreleasepool {
        testModeBackend();
        testStopInDirectory();
        assert(!transientPhase(IDLE) && !transientPhase(LIVE) && !transientPhase(DIRECT) && !transientPhase(TV_ONLY));
        assert(transientPhase(COUNTDOWN) && transientPhase(STABILIZING) && transientPhase(SWITCHING) &&
               transientPhase(CHECKING) && transientPhase(TRIAL) && transientPhase(MODE_CHECK) &&
               transientPhase(MODE_TRIAL) && transientPhase(UNPLUG_WAIT) && transientPhase(REPLUG_WAIT));
        state = (Mini){.io={testScan,testCreate,testDrop,testSave,changeMode,restoreMode,testHotplugPref}};
        Controller *controller = [Controller new];
        NSMenu *menu = [controller buildMenu];
        assert(!menu.autoenablesItems);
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
        for (unsigned i=0; i<count; ++i) assert(!rows[i].enabled);
        [controller coexistClicked:nil];
        assert(state.host.id == 3 && state.phase == IDLE && ![controller hasActivity]);
        for (unsigned i=0; i<count; ++i) assert(rows[i].enabled);
        // A real time delay is unnecessary: inject the shared monotonic timestamps.
        assert([rows[PROFILE_SHENZHOU_900].title containsString:@"临时切换海信"]);
        assert(![rows[PROFILE_SHENZHOU].title containsString:@"临时切换海信"]);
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
            bool expectWait = state.owned || state.change.saved || id == PROFILE_SHENZHOU || id == PROFILE_SHENZHOU_900;
            [controller choose:rows[id]];
            if (expectWait) {
                assert(state.phase == STABILIZING && held == PROFILE_COUNT && cancel.enabled && [controller hasActivity]);
                assert([cancel.title containsString:@"停止切换"]);
                double start = state.stableSince;
                for (int i=1; i<=HOST_STABLE_SEC; ++i) {
                    for (unsigned j=0; j<count; ++j) assert(!rows[j].enabled);
                    act(&state, TICK, start + i);
                    [controller render];
                }
            }
            if (id == PROFILE_SHENZHOU) {
                assert(state.phase == DIRECT && !state.owned && held == PROFILE_COUNT && ![controller hasActivity]);
                assert([cancel.title containsString:@"退出直用"] && !canToggleRestore(&state));
            } else if (id == PROFILE_SHENZHOU_900) {
                assert(state.phase == MODE_CHECK && !state.owned && held == PROFILE_COUNT && [controller hasActivity]);
                assert(accept.hidden && [cancel.title containsString:@"恢复原分辨率"]);
                [controller event:TICK];
                assert(state.phase == MODE_TRIAL && currentMode == &largeMode && retained == 1 && [controller hasActivity]);
                assert(!accept.hidden && accept.enabled && [accept.title containsString:@"保留主屏分辨率"]);
                [controller keep:nil];
                assert(state.phase == DIRECT && !canToggleRestore(&state) && accept.hidden && ![controller hasActivity]);
            } else {
                assert(held == id && state.phase == CHECKING && [controller hasActivity]);
                for (unsigned i=0; i<count; ++i) assert(!rows[i].enabled);
                [controller event:TICK];
                if (!confirmed[id]) {
                    assert(state.phase == TRIAL && state.mirrored && [controller hasActivity]);
                    [controller keep:nil];
                }
                assert(state.phase == LIVE && state.mirrored && ![controller hasActivity]);
                assert(canToggleRestore(&state));
            }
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
        assert(writes == 4 && !retained && currentMode == &panel);
        NSMenuItem *cable = nil;
        for (NSMenuItem *row in menu.itemArray) if (row.action == @selector(hotplugClicked:)) cable = row;
        assert(cable && cable.enabled && [cable.title containsString:@"HDMI 热插拔自动接管"]);
        assert(!cable.state && !hotplugPref && !state.hotplug);
        [controller hotplugClicked:cable];
        assert(cable.state && hotplugPref && state.hotplug && state.phase == IDLE);
        [controller coexistClicked:nil];
        [controller choose:rows[PROFILE_SHENZHOU_900]];
        double now = state.stableSince;
        for (int n=1; n<=4; n++) act(&state, TICK, now+n);
        assert(state.phase == MODE_TRIAL && retained == 1);
        act(&state, KEEP, now+5);
        assert(state.phase == DIRECT && currentMode == &largeMode);
        int baselineWrites = writes;
        disconnected = true;
        currentMode = &panel;
        act(&state, TICK, now+6);
        [controller render];
        assert(state.phase == UNPLUG_WAIT && state.takeover && state.view.list[0].id == 88 && [controller hasActivity]);
        assert(!retained && !state.change.saved && baselineWrites == writes);
        assert([cancel.title containsString:@"停止本次 HDMI 接管"] && cancel.enabled && accept.hidden);
        for (unsigned j=0; j<count; ++j) assert(!rows[j].enabled);
        for (int n=7; n<=10; n++) act(&state, TICK, now+n);
        [controller render];
        assert(state.phase == LIVE && held == PROFILE_SHENZHOU_900 && state.view.n == 1 && ![controller hasActivity]);
        assert(accept.hidden && !state.restore && !state.takeover && cable.state);
        assert(rows[PROFILE_SHENZHOU_900].state && !rows[PROFILE_SHENZHOU_900].enabled);
        disconnected = false;
        act(&state, TICK, now+11);
        [controller render];
        assert(state.phase == REPLUG_WAIT && held == PROFILE_COUNT && cancel.enabled && [controller hasActivity]);
        for (int n=12; n<=14; n++) act(&state,TICK,now+n);
        [controller render];
        assert(state.phase == DIRECT && state.profile == PROFILE_SHENZHOU && state.host.id == 3 && ![controller hasActivity]);
        assert(rows[PROFILE_SHENZHOU].state && !rows[PROFILE_SHENZHOU_900].state);
        assert(writes == baselineWrites && !retained && !state.owned && !state.change.saved);
        disconnected = true;
        act(&state,TICK,now+15);
        [controller hotplugClicked:cable];
        assert(!state.hotplug && !cable.state && !hotplugPref && state.phase == IDLE);
        act(&state,TICK,now+80);
        assert(held == PROFILE_COUNT && !state.owned && !retained);
        puts("PASS HDMI menu: #3 to #88 to large virtual to original, release without mode write, opt-out");
        disconnected = false;
        [controller event:TICK];
        assert([cable.title containsString:@"三台设备"]);
        [controller hotplugClicked:cable];
        [controller coexistClicked:nil];
        [controller choose:rows[PROFILE_HUAWEI]];
        [controller event:TICK];
        assert(state.phase == TRIAL && [accept.title isEqualToString:@"保留同屏"]);
        uint32_t initial = state.owned;
        double deadline = state.deadline;
        disconnected = true;
        [controller keep:nil]; // click queued before the HDMI cable was removed
        assert(state.phase == TRIAL && state.owned == initial && state.deadline == deadline);
        assert(!accept.hidden && accept.enabled && [accept.title isEqualToString:@"保留当前虚拟屏"]);
        [controller keep:nil];
        assert(state.phase == LIVE && state.owned == initial && !state.host.vendor);
        disconnected = false;
        [controller event:TICK];
        assert(state.phase == REPLUG_WAIT && !state.owned && held == PROFILE_COUNT);
        now = state.stableSince;
        for (int i=1; i<=3; ++i) act(&state,TICK,now+i);
        [controller render];
        assert(state.phase == TV_ONLY && state.host.id == 3 && state.profile == PROFILE_HUAWEI && ![controller hasActivity]);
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
        [controller choose:rows[PROFILE_IPAD]];
        assert(state.phase == CHECKING && [controller hasActivity]);
        [controller endActivity];
        assert(![controller hasActivity]);
        [controller endActivity];
        assert(![controller hasActivity]);
        displayReconfigured(3, kCGDisplayBeginConfigurationFlag, (__bridge void *)controller);
        assert(state.phase == CHECKING && ![controller hasActivity]);
        displayReconfigured(3, kCGDisplayAddFlag, (__bridge void *)controller);
        assert(state.phase == TRIAL && [controller hasActivity]);
        [controller keep:nil];
        assert(state.phase == LIVE && ![controller hasActivity]);
        [controller screensDidWake:nil];
        assert(state.phase == LIVE && ![controller hasActivity]);
        [controller stop:nil];
        assert(state.phase == IDLE && held == PROFILE_COUNT && ![controller hasActivity]);
        puts("PASS App Nap activity lifecycle & displayReconfigured begin-flag filter");
        puts("PASS Huawei menu: same display, new Keep label, TV-only status and automatic return");
        puts("PASS AppKit in-memory menu: 6 direct actions, #3 coexistence, stable wait, direct host, manual trial, stop");
    }
    return 0;
}
