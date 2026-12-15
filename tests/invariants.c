#include "../src/mini.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static Snapshot frame;
static bool allocated, pref;
static ProfileID activeProfile, savedProfile;
static unsigned creates, releases;
static Snapshot readFrame(void) { return frame; }
static uint32_t makeScreen(ProfileID id, Screen host, const char **error) {
    (void)error;
    assert(!allocated && !pref && canCreate(&frame, host));
    assert((unsigned)id < PROFILE_COUNT);
    activeProfile = id;
    allocated = true;
    ++creates;
    return 88 + id;
}
static void releaseScreen(void) {
    assert(allocated);
    allocated = false;
    ++releases;
}
static bool writePref(bool p, ProfileID id, Screen host, bool mirrored) {
    assert(!mirrored);
    assert(!host.vendor);
    if (p) {
        assert(allocated && id == activeProfile);
        savedProfile = id;
    }
    pref = p;
    return true;
}
static uint32_t rng = 42;
static uint32_t randomBits(void) { return rng = rng * 1664525U + 1013904223U; }
static void testLoginMenu(void) {
    const LoginAction expected[] = {
        [LOGIN_OFF] = LOGIN_ENABLE, [LOGIN_ON] = LOGIN_DISABLE,
        [LOGIN_PENDING] = LOGIN_SETTINGS, [LOGIN_UNAVAILABLE] = LOGIN_ENABLE
    };
    for (int shown = LOGIN_OFF; shown <= LOGIN_UNAVAILABLE; ++shown) {
        for (int current = LOGIN_OFF; current <= LOGIN_UNAVAILABLE; ++current) {
            LoginAction action = loginClick((LoginStatus)shown, (LoginStatus)current);
            assert(action == (shown == current ? expected[shown] : LOGIN_REFRESH));
        }
    }
    assert(loginClick((LoginStatus)99, (LoginStatus)99) == LOGIN_REFRESH);
    puts("PASS 17 simulated login menu decisions (no system registration)");
}
static void testHost(void) {
    Screen tv = {.id=3, .active=true, .main=true, .vendor=0x1234, .model=56, .serial=78};
    Screen host = {0};
    bool pair = false;
    ProfileID id;
    char key[RESTORE_CAP];
    assert(decodeRestore("", 0, &id, &host, &pair) && id == PROFILE_HUAWEI && !host.vendor);
    assert(decodeRestore("ipad", 4, &id, &host, &pair) && id == PROFILE_IPAD && !host.vendor);
    assert(encodeRestore(key, PROFILE_SHENZHOU, tv, false));
    assert(decodeRestore(key, strlen(key), &id, &host, &pair) && id == PROFILE_SHENZHOU);
    assert(!pair);
    assert(!host.id && host.vendor == tv.vendor && host.model == tv.model && host.serial == tv.serial);
    assert(!decodeRestore(key, strlen(key)-1, &id, &host, &pair));
    assert(!decodeRestore(key, strlen(key)+1, &id, &host, &pair));
    key[3] = '+';
    assert(!decodeRestore(key, strlen(key), &id, &host, &pair));
    Snapshot v = {.ok=true,.n=1,.list={tv}};
    assert(!allowed(v) && canCreate(&v, tv) && canCreate(&v, host));
    v.list[0].id++;
    assert(!canCreate(&v, tv) && canCreate(&v, host));
    v.list[0].serial++;
    assert(!canCreate(&v, host));
    v.list[0] = tv;
    v.list[0].active = false;
    assert(!canCreate(&v, host));
    v.list[0] = tv;
    v.list[0].vendor = MINI_VENDOR;
    assert(!canCreate(&v, v.list[0]));
    assert(!encodeRestore(key, PROFILE_HUAWEI, (Screen){0}, true));
    assert(encodeRestore(key, PROFILE_HUAWEI, tv, true) && !strncmp(key, "mi:", 3));
    assert(decodeRestore(key, strlen(key), &id, &host, &pair) && pair && id == PROFILE_HUAWEI);
    assert(!host.id && host.serial == tv.serial);
    key[0] = 'x';
    assert(!decodeRestore(key, strlen(key), &id, &host, &pair));
    assert(decodeRestore("ipad", 4, &id, &host, &pair) && !pair && !host.vendor);
    puts("PASS coexistence host and restore checks");
}
static void testCoexistenceTransition(void) {
    const Screen tv = {.id=3, .vendor=123, .model=456, .serial=7654321,
                       .active=true, .main=true, .w=1920, .h=1080,
                       .pw=3840, .ph=2160, .hz=60};
    const Screen huawei = {.id=89, .active=true, .w=1920, .h=1280,
                           .pw=3840, .ph=2560, .hz=60};
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Mini m = {.io={readFrame,makeScreen,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL}};
    act(&m, OPEN, 0);
    act(&m, COEXIST, 0);
    assert(m.host.id == tv.id && canSelect(&m, PROFILE_HUAWEI));
    selectProfile(&m, PROFILE_HUAWEI, 1);
    frame = (Snapshot){.ok=true, .n=2, .list={{.id=3},huawei}};
    act(&m, TICK, 1.5);
    assert(m.phase == CHECKING && allocated && !canSelect(&m, PROFILE_IPAD));
    frame.list[0] = tv;
    frame.list[0].main = false;
    frame.list[1].main = true;
    act(&m, KEEP, 3.99);
    assert(m.phase == CHECKING && !canToggleRestore(&m));
    frame.list[0] = tv;
    frame.list[1] = huawei;
    act(&m, TICK, 4);
    assert(m.phase == TRIAL && m.problemSince < 0);
    act(&m, KEEP, 5);
    assert(m.phase == LIVE && m.host.id == tv.id && !m.diagnostic[0]);
    act(&m, STOP, 6);
    assert(!allocated && !m.host.id && !m.restore);
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    act(&m, COEXIST, 7);
    selectProfile(&m, PROFILE_HUAWEI, 7);
    frame = (Snapshot){.ok=true, .n=2, .list={tv,huawei}};
    frame.list[1].ph = huawei.h;
    act(&m, TICK, 17);
    assert(!allocated && m.phase == IDLE && m.host.id == tv.id);
    assert(!canSelect(&m, PROFILE_IPAD) && !canToggleRestore(&m));
    assert(strstr(m.diagnostic, "3840×1280 px") && !strstr(m.diagnostic, "7654321"));
    frame.n = 1;
    act(&m, TICK, 18);
    assert(canSelect(&m, PROFILE_HUAWEI) && strstr(m.diagnostic, "3840×1280 px"));
    selectProfile(&m, PROFILE_HUAWEI, 19);
    assert(!m.diagnostic[0]);
    frame = (Snapshot){.ok=true, .n=2, .list={tv,tv}};
    act(&m, TICK, 19.1);
    assert(!allocated && !m.restore && m.phase == IDLE && creates == releases);
    act(&m, QUIT, 20);
    assert(!m.host.id && creates == 3);
    puts("PASS coexistence transition, failure snapshot and duplicate ID checks");
}
static uint32_t createReportDisplay(ProfileID id, Screen host, const char **error) {
    assert(host.id == 3 && id == PROFILE_HUAWEI);
    (void)makeScreen(id, host, error);
    return 36;
}
static void testReportedMirror(void) {
    // Reproduce the reported #36 -> #3 snapshot with synthetic device metadata.
    const Screen tv = {.id=3, .vendor=123, .model=456, .active=true, .main=true,
                       .w=1920, .h=1080, .pw=3840, .ph=2160, .hz=60};
    const Screen huawei = {.id=36, .active=true, .main=true, .mirror=true,
                           .w=1920, .h=1280, .pw=3840, .ph=2560, .hz=60};
    Screen follower = tv;
    follower.active = follower.main = false;
    follower.mirror = true;
    follower.h = 1280;
    follower.ph = 2560;
    frame = (Snapshot){.ok=true,.n=1,.list={tv}};
    Mini m = {.io={readFrame,createReportDisplay,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL}};
    act(&m, OPEN, 0);
    act(&m, COEXIST, 0);
    selectProfile(&m, PROFILE_HUAWEI, 0);
    assert(m.owned == 36 && m.phase == CHECKING);
    frame = (Snapshot){.ok=true,.n=2,.list={huawei,follower}};
    act(&m, TICK, 1);
    assert(m.phase == TRIAL && m.mirrored && m.deadline == 46 && !m.diagnostic[0]);
    assert(strstr(m.note, "保留同屏"));
    frame.list[1].mirrorOf = 36;
    act(&m, TICK, 10);
    assert(m.phase == TRIAL && m.deadline == 46 && m.host.id == 3);
    act(&m, KEEP, 45.99);
    assert(m.phase == LIVE && m.mirrored && m.owned == 36 && canToggleRestore(&m));
    act(&m, STOP, 47);
    assert(!allocated && !m.owned && !m.host.id && !m.mirrored);
    frame = (Snapshot){.ok=true,.n=1,.list={tv}};
    act(&m, COEXIST, 48);
    selectProfile(&m, PROFILE_HUAWEI, 48);
    Screen extended = huawei;
    extended.main = extended.mirror = false;
    frame = (Snapshot){.ok=true,.n=2,.list={tv,extended}};
    act(&m, TICK, 49);
    assert(m.phase == TRIAL && !m.mirrored);
    frame = (Snapshot){.ok=true,.n=2,.list={follower,huawei}};
    act(&m, KEEP, 50); // queued for another layout
    assert(m.phase == TRIAL && m.mirrored && m.deadline == 94);
    act(&m, KEEP, 51);
    assert(m.phase == LIVE && m.mirrored);
    frame.list[0].mirrorOf = 99;
    act(&m, TICK, 52);
    assert(m.phase == IDLE && !allocated && creates == releases);
    puts("PASS observed Huawei #36 and original #3, trial deadline and stale confirmation");
}
static uint32_t createHuawei106(ProfileID id, Screen host, const char **error) {
    assert(host.id == 3 && id == PROFILE_HUAWEI);
    (void)makeScreen(id, host, error);
    return 106;
}
static void testReportedDisconnect(void) {
    const Screen tv = {.id=3,.vendor=0x20a3,.model=47,.hisense=true,.active=true,.main=true,
                       .w=1920,.h=1080,.pw=3840,.ph=2160,.hz=60};
    const Screen huawei = {.id=106,.vendor=MINI_VENDOR,.active=true,.main=true,
                           .w=1920,.h=1280,.pw=3840,.ph=2560,.hz=60};
    for (int pass=0; pass<5; ++pass) {
        unsigned before = creates;
        Mini m = {.io={readFrame,createHuawei106,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL},.hotplug=true};
        frame = (Snapshot){.ok=true,.n=1,.list={tv}};
        act(&m,OPEN,0);
        act(&m,COEXIST,0);
        selectProfile(&m,PROFILE_HUAWEI,0);
        frame = (Snapshot){.ok=true,.n=2,.list={huawei,tv}};
        frame.list[0].mirror = frame.list[1].mirror = true;
        frame.list[1].mirrorOf = 106;
        frame.list[1].active = frame.list[1].main = false;
        act(&m,TICK,1);
        assert(m.phase == TRIAL && m.mirrored && m.deadline == 46);
        frame = (Snapshot){.ok=true,.n=1,.list={huawei}};
        if (pass == 4) frame.list[0].id = 107; // same dimensions, foreign ID
        if (pass == 3) frame.list[0].mirrorOf = 3; // inconsistent pending mirror
        if (pass == 1) selectProfile(&m,PROFILE_IPAD,12);
        else act(&m,KEEP,pass == 2 ? 46 : 12); // input was for the previous layout
        if (pass >= 2) {
            if (pass == 3) {
                assert(m.problemSince >= 0 && !canSelect(&m,PROFILE_IPAD));
                act(&m,TICK,15);
            }
            assert(m.phase == IDLE && !m.owned && m.diagnostic[0]);
        } else {
            assert(m.phase == TRIAL && m.deadline == 46 && !m.mirrored && !m.host.id);
            assert(m.owned == 106 && m.profile == PROFILE_HUAWEI && m.linkedTV.id == 3);
            assert(!m.restore && !m.diagnostic[0] && creates == before + 1 && releases == before);
            act(&m,KEEP,45.99);
            assert(m.phase == LIVE && m.owned == 106);
            frame = (Snapshot){.ok=true,.n=1,.list={tv}};
            act(&m,TICK,48);
            assert(m.phase == REPLUG_WAIT && !m.owned && releases == before + 1);
            for (int t=49; t<=51; ++t) act(&m,TICK,t);
            assert(m.phase == TV_ONLY && m.host.id == 3 && m.profile == PROFILE_HUAWEI);
            assert(canSelect(&m,PROFILE_HUAWEI) && !m.restore && !canToggleRestore(&m));
            assert(!m.diagnostic[0] && !m.change.saved);
        }
        act(&m,STOP,55);
        assert(creates == before + 1 && releases == creates && !allocated && !pref);
    }
    puts("PASS Huawei #106, #3 removal, stale clicks, original deadline, mirror/identity guards, TV return");
}
static void testShenzhouSizes(void) {
    const Profile standard = profiles[PROFILE_SHENZHOU], large = profiles[PROFILE_SHENZHOU_900];
    assert(standard.number == 3 && large.number == 4);
    assert(standard.w * 9 == standard.h * 16 && large.w * 9 == large.h * 16);
    assert(large.w * 6 == standard.w * 5 && large.h * 6 == standard.h * 5);
    const char legacy[] = "mi:0000002a:0000007b:00000000:shenzhou";
    Screen host;
    ProfileID id;
    bool pair;
    char key[RESTORE_CAP];
    assert(decodeRestore("shenzhou", 8, &id, &host, &pair));
    assert(id == PROFILE_SHENZHOU && !pair && !host.vendor);
    assert(decodeRestore(legacy, sizeof legacy - 1, &id, &host, &pair));
    assert(id == PROFILE_SHENZHOU && pair && host.vendor == 42 && host.model == 123);
    assert(encodeRestore(key, id, host, pair) && !strcmp(legacy, key));
    for (int mirror = 0; mirror <= 1; ++mirror) {
        assert(encodeRestore(key, PROFILE_SHENZHOU_900, host, mirror));
        assert(!strcmp(key + 2, ":0000002a:0000007b:00000000:shenzhou-900"));
        assert(!decodeRestore(key, strlen(key)-1, &id, &host, &pair));
        assert(decodeRestore(key, strlen(key), &id, &host, &pair));
        assert(id == PROFILE_SHENZHOU_900 && pair == mirror);
    }
    assert(encodeRestore(key, PROFILE_SHENZHOU_900, (Screen){0}, false));
    assert(!strcmp(key, "shenzhou-900"));
    assert(decodeRestore(key, strlen(key), &id, &host, &pair));
    assert(id == PROFILE_SHENZHOU_900 && !pair && !host.vendor);
    puts("PASS Shenzhou 16:9 sizes, legacy restore and independent 900p restore");
}
static void testLargeSizes(void) {
    const struct {
        ProfileID standard, large;
        unsigned standardNumber, largeNumber;
        const char *standardKey, *largeKey;
    } pairs[] = {
        {PROFILE_IPAD, PROFILE_IPAD_900, 2, 5, "ipad", "ipad-900"},
        {PROFILE_HUAWEI, PROFILE_HUAWEI_1064, 1, 6, "huawei", "huawei-1064"},
        {PROFILE_SHENZHOU, PROFILE_SHENZHOU_900, 3, 4, "shenzhou", "shenzhou-900"},
    };
    Screen tv = {.id=3, .vendor=42, .model=123}, parsed;
    ProfileID decoded;
    bool mirror;
    char key[RESTORE_CAP];
    for (unsigned i=0; i<sizeof pairs/sizeof *pairs; ++i) {
        Profile std = profiles[pairs[i].standard], large = profiles[pairs[i].large];
        assert(std.number == pairs[i].standardNumber && large.number == pairs[i].largeNumber);
        assert(!strcmp(std.key, pairs[i].standardKey) && !strcmp(large.key, pairs[i].largeKey));
        assert(std.w * large.h == std.h * large.w);
        assert(large.w * 119 <= std.w * 100 && std.w * 100 <= large.w * 123);
        assert(large.w * SCALE % 8 == 0 && large.h * SCALE % 8 == 0);
        for (unsigned layout=0; layout<3; ++layout) {
            Screen host = layout ? tv : (Screen){0};
            assert(encodeRestore(key, pairs[i].large, host, layout == 2));
            assert(!decodeRestore(key, strlen(key)-1, &decoded, &parsed, &mirror));
            assert(decodeRestore(key, strlen(key), &decoded, &parsed, &mirror));
            assert(decoded == pairs[i].large && mirror == (layout == 2));
            assert(!parsed.id && parsed.vendor == host.vendor && parsed.model == host.model);
        }
    }
    puts("PASS three large sizes: same aspect ratios, stable keys, headless/extended/mirror restore");
}
static int driftAfter;
static Snapshot finalDrift(void) {
    Snapshot v = frame;
    if (driftAfter > 0 && !--driftAfter) v.list[0].hz = 30;
    return v;
}
static void testStableHost(void) {
    const Screen tv = {.id=3,.vendor=42,.model=123,.active=true,.main=true,
                       .w=1920,.h=1080,.pw=3840,.ph=2160,.hz=60};
    frame = (Snapshot){.ok=true,.n=1,.list={tv}};
    Mini m = {.io={finalDrift,makeScreen,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL}};
    unsigned before = creates;
    act(&m, OPEN, 0);
    act(&m, COEXIST, 0);
    selectProfile(&m, PROFILE_SHENZHOU, 0);
    assert(m.phase == STABILIZING && !m.owned && !canSelect(&m, PROFILE_IPAD));
    for (unsigned i=0; i<20; ++i) act(&m, TICK, 0);
    assert(m.stableSamples == 1);
    act(&m, TICK, 1);
    act(&m, TICK, 5); // A long gap must start a new sample window.
    assert(m.phase == STABILIZING && m.stableSamples == 1);
    act(&m, TICK, 6);
    act(&m, TICK, 7);
    assert(m.phase == STABILIZING && m.stableSamples == 3);
    act(&m, TICK, 8);
    assert(m.phase == DIRECT && m.host.id == 3 && !m.owned && !m.mirrored);
    assert(!canSelect(&m, PROFILE_SHENZHOU) && canSelect(&m, PROFILE_IPAD));
    assert(!canSubmit(&frame, tv, PROFILE_SHENZHOU));
    assert(canSubmit(&frame, tv, PROFILE_IPAD));
    Snapshot changed = frame;
    changed.list[0].pw = 1920;
    assert(!canSubmit(&changed, tv, PROFILE_IPAD));
    selectProfile(&m, PROFILE_SHENZHOU_900, 9);
    act(&m, TICK, 10);
    act(&m, TICK, 11);
    driftAfter = 2; // Change between the final timer read and the submit recheck.
    act(&m, TICK, 12);
    assert(m.phase == IDLE && m.diagnostic[0] && creates == before);
    selectProfile(&m, PROFILE_SHENZHOU, 13);
    act(&m, TICK, 14);
    act(&m, TICK, 15);
    act(&m, TICK, 16);
    assert(m.phase == DIRECT);
    frame.list[0].serial = 100;
    selectProfile(&m, PROFILE_HUAWEI, 17);
    assert(m.phase == IDLE && !m.owned && creates == before && !m.host.id);
    puts("PASS host stability, stale inputs, sleep gap, final recheck, direct display never owned");
}
static void testModeGuards(void) {
    Screen tv = {.id=3,.vendor=0x20a3,.model=47,.active=true,.main=true,.hisense=true,
                 .modeID=1,.w=1920,.h=1080,.pw=3840,.ph=2160,.hz=60};
    Snapshot v = {.ok=true,.n=1,.list={tv}};
    ProfileID large = PROFILE_SHENZHOU_900;
    assert(canChangeMode(&v,tv,large));
    // Hisense may host a Shenzhou virtual main display when layout is available.
    assert(canSubmit(&v,tv,large) && canSubmit(&v,tv,PROFILE_SHENZHOU));
    assert(!canChangeMode(&v,tv,PROFILE_IPAD) && !canChangeMode(&v,tv,PROFILE_SHENZHOU));
    assert(!canChangeMode(&v,tv,PROFILE_COUNT));
    v.list[0].modeID = 22;
    assert(!canChangeMode(&v,tv,large));
    v.list[0] = tv;
    v.list[0].hisense = false;
    assert(!canChangeMode(&v,tv,large));
    Screen target = tv;
    target.w=1600; target.h=900; target.pw=3200; target.ph=1800; target.modeID=2;
    assert(modeScore(target,large,true,false,60) == 3);
    assert(modeScore(target,large,true,false,59.94) == 2);
    assert(!modeScore(target,large,true,true,60) && !modeScore(target,large,false,false,60));
    assert(!modeScore(target,PROFILE_COUNT,true,false,60));
    Screen wrong = target;
    wrong.pw = 1600;
    assert(!modeScore(wrong,large,true,false,60));
    wrong = target;
    wrong.ph = 900;
    assert(!modeScore(wrong,large,true,false,60));
    wrong = target;
    wrong.hz = 0;
    assert(!modeScore(wrong,large,true,false,60));
    wrong.hz = 59.94;
    assert(modeScore(wrong,large,true,false,60) == 1);
    ModeChange change = {.saved=&tv,.target=target};
    v.list[0] = target;
    assert(undoAction(&v,tv,&change,false) == UNDO_APPLY);
    v.list[0].modeID = 55;
    assert(undoAction(&v,tv,&change,false) == UNDO_UNSAFE);
    v.list[0].serial++;
    assert(undoAction(&v,tv,&change,true) == UNDO_UNSAFE);
    v.list[0] = tv;
    assert(undoAction(&v,tv,&change,false) == UNDO_ALREADY);
    v.list[0].mirrorOf = 42;
    assert(undoAction(&v,tv,&change,true) == UNDO_UNSAFE);
    puts("PASS native mode eligibility, ranking, foreign display and rollback guard");
}
static unsigned hotplugScanCount;
static Snapshot changedDuringHandoff(void) {
    Snapshot value = frame;
    if (hotplugScanCount && !--hotplugScanCount)
        value.list[0] = (Screen){.id=91,.main=true,.active=true,.vendor=7,.model=8};
    return value;
}
static void testHotplugRaces(void) {
    const Screen tv = {.id=3,.vendor=0x20a3,.model=47,.hisense=true,.active=true,.main=true,
                       .w=1920,.h=1080,.pw=3840,.ph=2160,.hz=60};
    const Screen placeholder88 = {.id=88,.vendor=0x756e6b6e,.model=0x76697274,.main=true,
                                  .active=true,.w=1920,.h=1080,.pw=1920,.ph=1080,.hz=60};
    unsigned before = creates;
    for (int pass=0; pass<3; ++pass) {
        Mini m = {.io={changedDuringHandoff,makeScreen,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL},
                  .hotplug=true,.host=tv,.phase=DIRECT,.profile=PROFILE_SHENZHOU};
        frame = (Snapshot){.ok=true,.n=1,.list={placeholder88}};
        // A selection queued on the old host must not start another profile.
        selectProfile(&m,PROFILE_HUAWEI,0);
        assert(m.phase == UNPLUG_WAIT && !m.owned && m.profile == PROFILE_SHENZHOU);
        for (int i=0; i<50; ++i) act(&m,TICK,0);
        assert(m.stableSamples == 1);
        act(&m,TICK,1);
        act(&m,TICK,4);
        assert(m.phase == UNPLUG_WAIT && m.stableSamples == 1);
        if (pass) frame.list[0] = tv;
        act(&m,TICK,5);
        act(&m,TICK,6);
        if (pass) act(&m,TICK,7);
        assert(m.phase == (pass ? REPLUG_WAIT : UNPLUG_WAIT));
        if (pass == 2) act(&m,STOP,8);
        else {
            hotplugScanCount = 2; // conflict in the narrow final preflight window
            act(&m,TICK,pass ? 8 : 7);
            assert(m.diagnostic[0] && !hotplugScanCount);
        }
        assert(m.phase == IDLE && !m.owned && !m.takeover && m.hotplug && creates == before);
        frame.list[0] = placeholder88;
        act(&m,TICK,120);
        assert(m.phase == IDLE && creates == before);
    }
    puts("PASS HDMI stale selection, duplicate ticks, delayed timer, final scan races and stop");
}
static unsigned layoutCalls, undoLayoutCalls;
static bool layoutActive, layoutSavedPref;
static const char *mockSetLayout(Screen host, uint32_t owned, bool mirror, bool virtualMain) {
    (void)mirror;
    (void)virtualMain;
    assert(allocated && host.hisense && owned == 88u + (unsigned)activeProfile);
    assert(!layoutActive);
    ++layoutCalls;
    layoutActive = true;
    return NULL;
}
static const char *mockUndoLayout(Screen host, uint32_t owned) {
    assert(allocated && host.hisense && owned == 88u + (unsigned)activeProfile);
    if (!layoutActive) return NULL;
    ++undoLayoutCalls;
    layoutActive = false;
    return NULL;
}
static bool saveCoexistPref(bool p, ProfileID id, Screen host, bool mirrored) {
    (void)mirrored;
    if (p) assert(allocated && id == activeProfile && host.vendor);
    layoutSavedPref = p;
    return true;
}
static void testLayoutSettleAndTimeout(void) {
    const Screen tv = {.id=3, .vendor=0x20a3, .model=47, .serial=9, .hisense=true,
                       .active=true, .main=true, .w=1920, .h=1080,
                       .pw=3840, .ph=2160, .hz=60};
    Screen tvSide = tv;
    tvSide.main = false;
    const Screen shenzhouSide = {.id=88+PROFILE_SHENZHOU, .vendor=MINI_VENDOR, .active=true,
                                 .main=false, .w=1920, .h=1080, .pw=3840, .ph=2160, .hz=60};
    const Screen huaweiMain = {.id=88+PROFILE_HUAWEI, .vendor=MINI_VENDOR, .active=true,
                               .main=true, .w=1920, .h=1280, .pw=3840, .ph=2560, .hz=60};

    // 1. Manual Hisense + Shenzhou: delayed 1-2s main flag update settles within SETTLE_SEC
    // without calling setLayout a second time, then enters TRIAL.
    layoutCalls = undoLayoutCalls = 0;
    layoutActive = layoutSavedPref = false;
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Mini m = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout}};
    act(&m, OPEN, 0);
    act(&m, COEXIST, 0);
    selectProfile(&m, PROFILE_SHENZHOU, 0);
    for (int t = 1; t <= 3; ++t) act(&m, TICK, t);
    assert(m.phase == CHECKING && m.owned == 88 + PROFILE_SHENZHOU && layoutCalls == 0);
    frame = (Snapshot){.ok=true, .n=2, .list={tv, shenzhouSide}};
    act(&m, TICK, 4);
    assert(m.phase == CHECKING && m.layoutApplied && layoutCalls == 1 && !m.diagnostic[0]);
    assert(strstr(m.note, "等待系统完成屏幕重排"));
    act(&m, TICK, 5);
    act(&m, TICK, 6);
    assert(m.phase == CHECKING && layoutCalls == 1 && undoLayoutCalls == 0 && !m.diagnostic[0]);
    frame.list[0].main = false;
    frame.list[1].main = true;
    act(&m, TICK, 6.5);
    assert(m.phase == TRIAL && m.problemSince < 0 && layoutCalls == 1 && !m.diagnostic[0]);
    // A layout change click arriving at exact TRIAL deadline must not revive the expired trial.
    chooseLayout(&m, true, m.deadline);
    assert(m.phase == IDLE && !allocated && !m.owned && layoutCalls == 1 && undoLayoutCalls == 1);

    // 2. Automatic restore: delayed 1-2s main flag update after setLayout settles -> LIVE.
    layoutCalls = undoLayoutCalls = 0;
    layoutActive = false;
    layoutSavedPref = true;
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Screen savedHost = {.vendor=tv.vendor, .model=tv.model, .serial=tv.serial};
    Mini autoM = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout},
                  .restore=true, .profile=PROFILE_HUAWEI, .host=savedHost, .mirrored=false};
    act(&autoM, OPEN, 0);
    assert(autoM.phase == COUNTDOWN && !autoM.wantMirror);
    act(&autoM, TICK, LOGIN_SEC);
    assert(autoM.phase == CHECKING && autoM.automatic && autoM.owned == 88 + PROFILE_HUAWEI && !layoutSavedPref);
    frame = (Snapshot){.ok=true, .n=2, .list={tvSide, huaweiMain}};
    act(&autoM, TICK, LOGIN_SEC + 1);
    assert(autoM.phase == CHECKING && autoM.layoutApplied && layoutCalls == 1 && !autoM.diagnostic[0]);
    act(&autoM, TICK, LOGIN_SEC + 2);
    act(&autoM, TICK, LOGIN_SEC + 3);
    assert(autoM.phase == CHECKING && layoutCalls == 1 && undoLayoutCalls == 0 && !autoM.diagnostic[0]);
    frame.list[0].main = true;
    frame.list[1].main = false;
    act(&autoM, TICK, LOGIN_SEC + 3.5);
    assert(autoM.phase == LIVE && autoM.restore && layoutSavedPref && layoutCalls == 1 && !autoM.diagnostic[0]);
    act(&autoM, STOP, LOGIN_SEC + 5);
    assert(autoM.phase == IDLE && !allocated && !layoutSavedPref && undoLayoutCalls == 1);

    // 3. Exceeding SETTLE_SEC and CHECK_SEC without target layout: single failure to IDLE, no retry.
    layoutCalls = undoLayoutCalls = 0;
    layoutActive = false;
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Mini settleFail = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout}};
    act(&settleFail, OPEN, 0);
    act(&settleFail, COEXIST, 0);
    selectProfile(&settleFail, PROFILE_HUAWEI, 0);
    unsigned createdBefore = creates;
    frame = (Snapshot){.ok=true, .n=2, .list={tvSide, huaweiMain}};
    act(&settleFail, TICK, 1);
    assert(settleFail.phase == CHECKING && layoutCalls == 1);
    act(&settleFail, TICK, 2);
    act(&settleFail, TICK, 3);
    assert(settleFail.phase == CHECKING && layoutCalls == 1);
    act(&settleFail, TICK, 1 + SETTLE_SEC);
    assert(settleFail.phase == IDLE && !allocated && !settleFail.owned && settleFail.diagnostic[0]);
    assert(layoutCalls == 1 && undoLayoutCalls == 1);
    for (int t = 1 + SETTLE_SEC + 1; t <= 1 + CHECK_SEC + 5; ++t) act(&settleFail, TICK, t);
    assert(settleFail.phase == IDLE && !allocated && creates == createdBefore && layoutCalls == 1);

    layoutCalls = undoLayoutCalls = 0;
    layoutActive = false;
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Mini checkFail = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout}};
    act(&checkFail, OPEN, 0);
    act(&checkFail, COEXIST, 0);
    selectProfile(&checkFail, PROFILE_HUAWEI, 0);
    createdBefore = creates;
    for (int t = 1; t < CHECK_SEC; ++t) {
        act(&checkFail, TICK, t);
        assert(checkFail.phase == CHECKING && !layoutCalls);
    }
    act(&checkFail, TICK, CHECK_SEC);
    assert(checkFail.phase == IDLE && !allocated && !checkFail.owned);
    assert(strstr(checkFail.diagnostic, "未能形成目标扩展布局"));
    for (int t = CHECK_SEC + 1; t <= CHECK_SEC + 5; ++t) act(&checkFail, TICK, t);
    assert(checkFail.phase == IDLE && !allocated && creates == createdBefore && !layoutCalls);

    // 4. Late manual layout switch at t=8.5 during CHECKING must reset the 10s CHECK_SEC
    // deadline (to 18.5) so a 2s rearrange finishing at t=10.5 enters TRIAL instead of expiring at t=10.
    layoutCalls = undoLayoutCalls = 0;
    layoutActive = false;
    frame = (Snapshot){.ok=true, .n=1, .list={tv}};
    Mini lateSwitch = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout}};
    act(&lateSwitch, OPEN, 0);
    act(&lateSwitch, COEXIST, 0);
    selectProfile(&lateSwitch, PROFILE_HUAWEI, 0);
    assert(lateSwitch.phase == CHECKING && lateSwitch.deadline == CHECK_SEC);
    Screen huaweiZeroHz = {.id=88+PROFILE_HUAWEI, .vendor=MINI_VENDOR, .active=true,
                           .main=false, .w=1920, .h=1280, .pw=3840, .ph=2560, .hz=0};
    frame = (Snapshot){.ok=true, .n=2, .list={tv, huaweiZeroHz}};
    act(&lateSwitch, TICK, 8);
    assert(lateSwitch.phase == CHECKING && lateSwitch.deadline == CHECK_SEC);
    chooseLayout(&lateSwitch, true, 8.5);
    assert(lateSwitch.phase == CHECKING && lateSwitch.wantMirror && layoutCalls == 1);
    assert(lateSwitch.deadline == 8.5 + CHECK_SEC && lateSwitch.settleUntil == 8.5 + SETTLE_SEC);
    act(&lateSwitch, TICK, 9.5);
    assert(lateSwitch.phase == CHECKING && layoutCalls == 1 && !lateSwitch.diagnostic[0]);
    // At t=10.0 (past original deadline=10), mirror forms with transitional 0 Hz; must keep waiting.
    Screen huaweiMirror = huaweiZeroHz;
    huaweiMirror.main = huaweiMirror.mirror = true;
    Screen tvFollower = tv;
    tvFollower.main = tvFollower.active = false;
    tvFollower.mirror = true;
    tvFollower.mirrorOf = huaweiMirror.id;
    frame = (Snapshot){.ok=true, .n=2, .list={huaweiMirror, tvFollower}};
    act(&lateSwitch, TICK, 10.0);
    assert(lateSwitch.phase == CHECKING && layoutCalls == 1 && !lateSwitch.diagnostic[0]);
    // At t=10.5 (2s after chooseLayout, > old deadline=10, < new deadline=18.5), 60 Hz mirror settles -> TRIAL.
    frame.list[0].hz = 60;
    act(&lateSwitch, TICK, 10.5);
    assert(lateSwitch.phase == TRIAL && lateSwitch.mirrored && layoutCalls == 1 && !lateSwitch.diagnostic[0]);
    act(&lateSwitch, STOP, 11);
    assert(lateSwitch.phase == IDLE && !allocated && undoLayoutCalls == 1);
    puts("PASS Hisense setLayout delayed main settle (manual TRIAL / auto LIVE), late CHECKING deadline reset, timeout to IDLE");
}
static void testShenzhouVirtualMainSwitch(void) {
    const Screen tv = {.id=3, .vendor=0x20a3, .model=47, .serial=9, .hisense=true,
                       .active=true, .main=true, .w=1920, .h=1080,
                       .pw=3840, .ph=2160, .hz=60};
    Screen tvSide = tv;
    tvSide.main = false;
    const Screen szSide = {.id=88+PROFILE_SHENZHOU, .vendor=MINI_VENDOR, .active=true,
                           .main=false, .w=1920, .h=1080, .pw=3840, .ph=2160, .hz=60};
    const Screen szMain = {.id=88+PROFILE_SHENZHOU, .vendor=MINI_VENDOR, .active=true,
                           .main=true, .w=1920, .h=1080, .pw=3840, .ph=2160, .hz=60};
    const ProfileID targets[] = {PROFILE_HUAWEI, PROFILE_IPAD};
    for (unsigned i = 0; i < sizeof targets / sizeof *targets; ++i) {
        ProfileID target = targets[i];
        const Profile *tp = &profiles[target];
        layoutCalls = undoLayoutCalls = 0;
        layoutActive = layoutSavedPref = false;
        frame = (Snapshot){.ok=true, .n=1, .list={tv}};
        Mini m = {.io={readFrame,makeScreen,releaseScreen,saveCoexistPref,NULL,NULL,NULL,mockSetLayout,mockUndoLayout}};
        act(&m, OPEN, 0);
        act(&m, COEXIST, 0);
        selectProfile(&m, PROFILE_SHENZHOU, 0);
        for (int t = 1; t <= 3; ++t) act(&m, TICK, t);
        frame = (Snapshot){.ok=true, .n=2, .list={tv, szSide}};
        act(&m, TICK, 4);
        frame = (Snapshot){.ok=true, .n=2, .list={szMain, tvSide}};
        act(&m, TICK, 4.5);
        act(&m, KEEP, 5);
        assert(m.phase == LIVE && m.owned == szMain.id && layoutCalls == 1);

        // Switch to Huawei/iPad while old Shenzhou is still online and tv.main is still false.
        selectProfile(&m, target, 10);
        assert(m.phase == SWITCHING && !m.owned && m.retiring == szMain.id);
        assert(undoLayoutCalls == 1 && !m.diagnostic[0]);
        act(&m, TICK, 11);
        assert(m.phase == SWITCHING && !m.diagnostic[0]);

        // Old Shenzhou retires offline, but Hisense briefly still reports tv.main == false.
        frame = (Snapshot){.ok=true, .n=1, .list={tvSide}};
        act(&m, TICK, 12);
        assert(m.phase == SWITCHING && !m.owned && !m.diagnostic[0]);

        // Hisense regains tv.main == true -> transitions cleanly into STABILIZING -> creates new display.
        frame = (Snapshot){.ok=true, .n=1, .list={tv}};
        act(&m, TICK, 13);
        assert(m.phase == STABILIZING && m.stableSamples == 1 && !m.retiring && !m.diagnostic[0]);
        for (int t = 14; t <= 16; ++t) act(&m, TICK, t);
        assert(m.phase == CHECKING && allocated && m.owned == 88u + (unsigned)target && m.profile == target);
        Screen tabletSide = {.id=88u+(unsigned)target, .vendor=MINI_VENDOR, .active=true, .main=false,
                             .w=tp->w, .h=tp->h, .pw=tp->w*SCALE, .ph=tp->h*SCALE, .hz=60};
        frame = (Snapshot){.ok=true, .n=2, .list={tv, tabletSide}};
        act(&m, TICK, 17);
        assert(m.phase == TRIAL && !m.mirrored && !m.diagnostic[0]);
        act(&m, KEEP, 18);
        assert(m.phase == LIVE && m.owned == tabletSide.id);
        act(&m, STOP, 19);
        assert(m.phase == IDLE && !allocated && !m.owned);
    }
    puts("PASS Shenzhou virtual-main switch to Huawei/iPad waits through retiring display and transient tv.main=false");
}
int main(void) {
    testHotplugRaces();
    testModeGuards();
    testStableHost();
    testShenzhouSizes();
    testLargeSizes();
    testLoginMenu();
    testHost();
    testCoexistenceTransition();
    testReportedMirror();
    testReportedDisconnect();
    testLayoutSettleAndTimeout();
    testShenzhouVirtualMainSwitch();
    creates = releases = 0;
    const Screen fallback = {.id=1, .vendor=0x756e6b6e, .model=0x76697274};
    const Screen own[PROFILE_COUNT] = {
        [PROFILE_IPAD] = {.id=88, .active=true, .main=true, .w=1584, .h=1100,
                          .pw=3168, .ph=2200, .hz=59.94},
        [PROFILE_HUAWEI] = {.id=89, .active=true, .main=true, .w=1920, .h=1280,
                            .pw=3840, .ph=2560, .hz=59.94},
        [PROFILE_SHENZHOU] = {.id=90, .active=true, .main=true, .w=1920, .h=1080,
                              .pw=3840, .ph=2160, .hz=59.94},
        [PROFILE_SHENZHOU_900] = {.id=91, .active=true, .main=true, .w=1600, .h=900,
                                  .pw=3200, .ph=1800, .hz=59.94},
        [PROFILE_IPAD_900] = {.id=92, .active=true, .main=true, .w=1296, .h=900,
                             .pw=2592, .ph=1800, .hz=59.94},
        [PROFILE_HUAWEI_1064] = {.id=93, .active=true, .main=true, .w=1596, .h=1064,
                                .pw=3192, .ph=2128, .hz=59.94},
    };
    ProfileID decoded;
    assert(!profileForKey("unknown", 7, &decoded));
    assert(!profileForKey("ipad\0x", 6, &decoded));
    assert(!profileForKey("shenzho", 7, &decoded));
    for (unsigned i = 0; i < PROFILE_COUNT; ++i) {
        assert(profileForKey(profiles[i].key, strlen(profiles[i].key), &decoded) && decoded == i);
        assert(exactRate(own[i]));
        for (unsigned j = 0; j < PROFILE_COUNT; ++j) {
            assert(exactSize(own[i], (ProfileID)j) == (i == j));
            if (i != j) assert(profiles[i].number != profiles[j].number);
        }
        Screen invalid = own[i];
        invalid.pw = invalid.w;
        assert(!exactSize(invalid, (ProfileID)i));
        invalid = own[i];
        invalid.ph = invalid.h;
        assert(!exactSize(invalid, (ProfileID)i));
    }
    frame = (Snapshot){.ok=true,.n=1,.list={fallback}};
    assert(allowed(frame));
    frame.list[0].serial = 1;
    assert(!allowed(frame));
    frame.list[0] = fallback;
    frame.list[0].mirror = true;
    assert(!allowed(frame));
    frame.list[0] = fallback;
    frame.n = 2;
    frame.list[1] = fallback;
    assert(!allowed(frame));
    frame = (Snapshot){.ok=true,.n=1,.list={fallback}};
    Mini m = {.io={readFrame,makeScreen,releaseScreen,writePref,NULL,NULL,NULL,NULL,NULL}};
    act(&m, OPEN, 0);
    assert(!canSelect(&m, PROFILE_COUNT));
    selectProfile(&m, PROFILE_COUNT, 0);
    assert(!creates);
    // A queued menu selection during verification cannot mask a new mirror.
    selectProfile(&m, PROFILE_IPAD, 0);
    assert(m.phase == CHECKING);
    frame.list[0] = own[PROFILE_IPAD];
    frame.list[0].mirror = true;
    selectProfile(&m, PROFILE_SHENZHOU, 0);
    assert(m.phase == IDLE && !allocated && creates == 1 && releases == 1);
    assert(!canSelect(&m, PROFILE_HUAWEI));
    double t = 0;
    unsigned switches = 0;
    for (int step=0; step<100000; ++step) {
        t += (randomBits() >> 27) / 3.0;
        frame = (Snapshot){.ok=true,.n=1,.list={allocated ? own[activeProfile] : fallback}};
        unsigned fault = randomBits() >> 28;
        switch(fault) {
            case 0: frame.ok = false; break;
            case 1: frame.list[0].mirror = true; break;
            case 2: frame.list[frame.n++] = (Screen){.id=33,.vendor=99}; break;
            case 3: frame.list[0].active = false; break;
            case 4: frame.list[0].hz = 30; break;
            case 5: frame.list[0].main = false; break;
            case 6: frame.list[0].ph = frame.list[0].h; break;
            case 7: frame.n = 0; break;
            default: break;
        }
        Event events[] = {KEEP, TOGGLE, TICK, TICK, TICK, STOP, QUIT};
        unsigned action = (randomBits() >> 16) % (PROFILE_COUNT + sizeof events/sizeof *events);
        bool selecting = action < PROFILE_COUNT;
        Event e = selecting ? TICK : events[action - PROFILE_COUNT];
        bool had = allocated;
        unsigned before = creates;
        Phase previous = m.phase;
        if (selecting) selectProfile(&m, (ProfileID)action, t);
        else act(&m,e,t);
        if (e == QUIT) act(&m,OPEN,t);
        assert(m.restore == pref);
        if (pref) assert(m.profile == savedProfile);
        assert(!!m.owned == allocated);
        if (allocated) assert(m.profile == activeProfile && m.owned == own[activeProfile].id);
        assert((m.phase == TRIAL || m.phase == CHECKING || m.phase == LIVE) == allocated);
        assert((m.phase == SWITCHING) == !!m.retiring);
        if (m.phase == SWITCHING) {
            assert(!pref && !allocated && activeProfile != m.profile);
            if (previous != SWITCHING) ++switches;
        }
        for (unsigned i = 0; i < PROFILE_COUNT; ++i) {
            if (canSelect(&m, (ProfileID)i)) {
                if (m.phase == IDLE) assert(allowed(frame));
                else assert(allocated && i != activeProfile && m.problemSince < 0 &&
                            (m.phase == TRIAL || m.phase == LIVE));
            }
        }
        assert(creates == releases + (unsigned)allocated);
        if (had || !allowed(frame)) assert(creates == before);
        if (fault == 1 || fault == 2 || e == STOP || e == QUIT) assert(!allocated);
        if (e == STOP) assert(!pref);
        if (m.phase == LIVE && m.problemSince < 0) {
            assert(frame.ok && frame.n == 1 && frame.list[0].id == m.owned);
            assert(exactSize(frame.list[0], m.profile) && exactRate(frame.list[0]));
            assert(frame.list[0].active && frame.list[0].main);
        }
    }
    act(&m,QUIT,t);
    assert(creates == releases && creates > 1000 && switches > 100);
    printf("PASS 100000 simulated events, %u balanced acquisitions/releases, %u switch requests\n",
           creates, switches);
}
