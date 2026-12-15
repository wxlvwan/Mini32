#include "mini.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool held, fail, badscan, disk, nosave, lost, mirror;
static bool wrong, lag, lingering, pair, savedPair, unlinked, badPeer;
static bool second, reverse, hostMirror, takeover, replaced, newID, inactive;
static double externalRate = HZ;
static bool autoCable, unpluggedTV, originalID;
static bool tv4k, tv900, tvKnown, noMode, lowMode, slowMode;
static bool rejectMode, wrongMode, undoFail, otherMode, switched;
static bool layoutFail, layoutHeld, virtualMainLayout;
static unsigned writes, undos, layouts, undolayouts;
static Screen previousMode;
static Screen savedHost;
static ProfileID current, saved = PROFILE_HUAWEI;
static double rate = HZ;
static unsigned creates, drops;
static int extra = 1;
static uint32_t displayID(void) { return 31 + profiles[current].number; }
static Snapshot scan(void) {
    Snapshot v = {.ok=!badscan};
    if ((held || lingering) && !lost) {
        const Profile *p = &profiles[current];
        unsigned scale = wrong ? 1 : SCALE;
        bool ownMain = extra <= 1 || takeover || (layoutHeld && !pair && virtualMainLayout);
        v.list[v.n++] = (Screen){.id=displayID(), .active=true, .main=ownMain,
            .mirror=mirror, .w=p->w, .h=p->h, .pw=p->w*scale, .ph=p->h*scale, .hz=rate};
    }
    if (extra > 1 || (extra == 1 && !held && !lingering))
        v.list[v.n++] = (Screen){.id=newID ? 10 : 9, .active=!inactive,
            .main=!(takeover || (layoutHeld && !pair && virtualMainLayout && (held || lingering))),
            .mirror=hostMirror, .serial=replaced ? 23 : 0,
            .vendor=extra == 1 ? 0x756e6b6e : 42,
            .model=extra == 1 ? 0x76697274 : (extra == 2 ? 123 : 0x76697274),
            .modeID=otherMode ? 77 : (tv900 ? 2 : 1), .hisense=tvKnown,
            .w=tv900 ? 1600 : 1920, .h=tv900 ? 900 : 1080,
            .pw=tv4k ? 3840 : (tv900 ? 3200 : 1920),
            .ph=tv4k ? 2160 : (tv900 ? 1800 : 1080), .hz=externalRate};
    if (extra == 1 && !held && !lingering) {
        Screen *s = &v.list[0];
        s->hisense = false;
        if (unpluggedTV)
            *s = (Screen){.id=88,.vendor=0x756e6b6e,.model=0x76697274,.main=true,.active=true,
                          .w=1920,.h=1080,.pw=1920,.ph=1080,.hz=60};
    }
    if (extra == 2 && originalID && !newID)
        v.list[v.n-1].id = 3;
    if (switched && wrongMode && extra == 2) v.list[0].pw = v.list[0].w;
    if (switched && otherMode && extra == 2) {
        Screen *s = &v.list[0];
        s->w = 1680; s->h = 945; s->pw = 3360; s->ph = 1890;
    }
    // Mirror the virtual display onto the original display, as observed
    // in the 0.4.1 report. Once released, the original returns to normal.
    if (pair && (held || lingering) && !lost && extra > 1) {
        Screen *own = &v.list[0], *host = &v.list[1];
        own->main = own->mirror = host->mirror = true;
        host->active = host->main = false;
        host->mirrorOf = badPeer ? 99 : (unlinked ? 0 : own->id);
        host->w = own->w;
        host->h = own->h;
        host->pw = own->pw;
        host->ph = own->ph;
        host->hz = own->hz;
    }
    if (second) v.list[v.n++] = (Screen){.id=11, .active=true, .vendor=51, .model=200};
    if (reverse && v.n == 2) {
        Screen tmp = v.list[0];
        v.list[0] = v.list[1];
        v.list[1] = tmp;
    }
    return v;
}
static uint32_t create(ProfileID id, Screen host, const char **error) {
    Snapshot v = scan();
    if (held || lingering || disk || switched || !canSubmit(&v, host, id)) abort();
    if (host.vendor && (extra != 2 || !host.id || host.id != v.list[0].id)) abort();
    current = id;
    held = true;
    creates++;
    if (fail) *error = "系统拒绝应用显示模式（applySettings）";
    return fail ? 0 : displayID();
}
static void drop(void) {
    if (!held) abort();
    if (layoutHeld) abort(); // Must undoLayout before drop when a layout write is active.
    lingering = lag;
    held = false;
    drops++;
}
static const char *setLayout(Screen host, uint32_t owned, bool mirror, bool virtualMain) {
    if (!held || owned != displayID() || !host.vendor || extra <= 1) abort();
    Snapshot v = scan();
    if (!v.ok || v.n != 2) abort();
    if (layoutFail) return "模拟系统拒绝同屏或扩展布局";
    layouts++;
    pair = mirror;
    virtualMainLayout = !mirror && virtualMain;
    layoutHeld = true;
    return NULL;
}
static const char *undoLayout(Screen host, uint32_t owned) {
    (void)host;
    (void)owned;
    if (!layoutHeld) return NULL;
    if (!held) abort();
    undolayouts++;
    layoutHeld = false;
    pair = false;
    virtualMainLayout = false;
    return NULL;
}
static bool save(bool b, ProfileID id, Screen host, bool mirrored) {
    if (nosave) return false;
    if (b) {
        char key[RESTORE_CAP];
        if (!encodeRestore(key, id, host, mirrored) ||
            !decodeRestore(key, strlen(key), &saved, &savedHost, &savedPair)) abort();
    }
    disk = b;
    return true;
}
static bool saveHotplug(bool on) {
    if (nosave) return false;
    autoCable = on;
    return true;
}
static void discardMode(void *savedMode) {
    if (savedMode != &previousMode || !switched) abort();
    switched = false;
}
static const char *changeMode(Screen host, ProfileID id, ModeChange *change) {
    Snapshot v = scan();
    if (held || lingering || switched || disk || !canChangeMode(&v, host, id)) abort();
    Screen candidate = host;
    candidate.modeID = id == PROFILE_SHENZHOU_900 ? 2 : 1;
    candidate.w = profiles[id].w;
    candidate.h = profiles[id].h;
    candidate.pw = candidate.w * (lowMode ? 1 : 2);
    candidate.ph = candidate.h * (lowMode ? 1 : 2);
    if (slowMode) candidate.hz = 30;
    if (!modeScore(candidate, id, !noMode, false, host.hz)) return "无匹配主屏模式";
    change->target = candidate;
    previousMode = host;
    change->saved = &previousMode;
    change->discard = discardMode;
    writes++;
    if (rejectMode) return "模拟系统拒绝切换";
    switched = true;
    tv900 = id == PROFILE_SHENZHOU_900;
    tv4k = !tv900;
    return NULL;
}
static const char *restoreMode(Screen host, const ModeChange *change, bool immediate) {
    if (change->saved != &previousMode || held || lingering || disk) abort();
    Snapshot v = scan();
    UndoAction action = undoAction(&v, host, change, immediate);
    switched = false;
    if (action == UNDO_UNSAFE) return "屏幕或模式已变化，未覆盖当前设置";
    if (action == UNDO_APPLY) {
        undos++;
        if (undoFail) return "未能确认恢复";
        tv4k = previousMode.pw == 3840;
        tv900 = !tv4k;
        externalRate = previousMode.hz;
    }
    return NULL;
}
static Mini fresh(void) {
    return (Mini){.io={scan,create,drop,save,changeMode,restoreMode,saveHotplug,setLayout,undoLayout},
                  .hotplug=autoCable,.restore=disk,.profile=saved,
                  .host=disk ? savedHost : (Screen){0},.mirrored=disk && savedPair};
}
static void show(Mini *m, int t, const char *arg) {
    char str[256] = "—";
    if (m->view.ok && m->view.n) formatScreen(m->view.list[0], str, sizeof str);
    printf("模拟 t=%d %s %s owned=%u created=%u dropped=%u restore=%d profile=%s host=%u online=%u | %s | %s",
           t, arg, phaseName(m->phase), m->owned, creates, drops, disk,
           m->phase == IDLE ? "-" : profiles[m->profile].key, m->host.id, m->view.n, m->note, str);
    for (unsigned i=1; m->view.ok && i<m->view.n; ++i) {
        formatScreen(m->view.list[i], str, sizeof str);
        printf(" | %s", str);
    }
    printf(" | writes=%u undos=%u mode=%d", writes, undos, !!m->change.saved);
    printf(" hotplug=%d takeover=%d", m->hotplug, m->takeover);
    printf(" layouts=%u undolayouts=%u wantMirror=%d layout=%d",
           layouts, undolayouts, m->wantMirror, m->layoutApplied);
    putchar('\n');
    if (m->hotplug != autoCable || (m->takeover && (!m->hotplug || m->restore ||
        m->change.saved || m->automatic || m->resumeRestore || m->host.vendor))) abort();
    if (!!m->change.saved != switched || (switched && (held || lingering || disk || m->resumeRestore))) abort();
    if (!!m->owned != held || creates != drops + (unsigned)held || disk != m->restore) abort();
    if ((held && m->profile != current) || (disk && m->profile != saved)) abort();
    if (!!layoutHeld != m->layoutApplied || layouts != undolayouts + (unsigned)layoutHeld) abort();
}
int simulate(int argc, char **argv) {
    Mini m = fresh();
    int t = 0;
    act(&m, OPEN, t);
    show(&m, t, "open");
    for (int i=0; i<argc; ++i) {
        const char *s = argv[i];
        Event e = TICK;
        ProfileID id = PROFILE_HUAWEI;
        if (!strcmp(s,"start") || profileForKey(s, strlen(s), &id)) {
            selectProfile(&m, id, t);
            show(&m, t, s);
            continue;
        }
        if (!strcmp(s,"coexist")) e = COEXIST;
        else if (!strcmp(s,"hotplug")) e = HOTPLUG;
        else if (!strcmp(s,"keep")) e = KEEP;
        else if (!strcmp(s,"stop")) e = STOP;
        else if (!strcmp(s,"toggle")) e = TOGGLE;
        else if (!strcmp(s,"reopen")) {
            act(&m, QUIT, t);
            m = fresh();
            e = OPEN;
        } else if (!strcmp(s,"empty")) extra = 0;
        else if (!strcmp(s,"placeholder")) extra = 1;
        else if (!strcmp(s,"physical")) extra = 2;
        else if (!strcmp(s,"foreign")) extra = 3;
        else if (!strcmp(s,"extra")) second = true;
        else if (!strcmp(s,"reverse")) reverse = !reverse;
        else if (!strcmp(s,"hostmirror")) hostMirror = true;
        else if (!strcmp(s,"inactive")) inactive = true;
        else if (!strcmp(s,"pair")) pair = true;
        else if (!strcmp(s,"layout-mirror")) { chooseLayout(&m, true, t); show(&m, t, s); continue; }
        else if (!strcmp(s,"layout-extend")) { chooseLayout(&m, false, t); show(&m, t, s); continue; }
        else if (!strcmp(s,"layoutfail")) layoutFail = true;
        else if (!strcmp(s,"unlinked")) unlinked = true;
        else if (!strcmp(s,"badpeer")) badPeer = true;
        else if (!strcmp(s,"takeover")) takeover = true;
        else if (!strcmp(s,"replace")) replaced = true;
        else if (!strcmp(s,"newid")) newID = true;
        else if (!strcmp(s,"unplug")) { extra=1; unpluggedTV=true; tvKnown=tv4k=tv900=false; }
        else if (!strcmp(s,"hisense") || !strcmp(s,"tv4k")) {
            originalID = !strcmp(s,"hisense");
            extra=2; tvKnown=tv4k=true; tv900=false;
        }
        else if (!strcmp(s,"tv900")) { extra=2; tvKnown=tv900=true; tv4k=false; }
        else if (!strcmp(s,"other4k")) { extra=2; tvKnown=tv900=false; tv4k=true; }
        else if (!strcmp(s,"nomode")) noMode=true;
        else if (!strcmp(s,"lowmode")) lowMode=true;
        else if (!strcmp(s,"slowmode")) slowMode=true;
        else if (!strcmp(s,"rejectmode")) rejectMode=true;
        else if (!strcmp(s,"wrongmode")) wrongMode=true;
        else if (!strcmp(s,"undofail")) undoFail=true;
        else if (!strcmp(s,"othermode")) otherMode=true;
        else if (!strcmp(s,"host1x")) tv900 = tv4k = false;
        else if (!strcmp(s,"hostzero")) externalRate = 0;
        else if (!strcmp(s,"host60")) externalRate = 60;
        else if (!strcmp(s,"host5994")) externalRate = 59.94;
        else if (!strcmp(s,"host30")) externalRate = 30;
        else if (!strcmp(s,"retired")) lingering = lag = false;
        else if (!strcmp(s,"mirror")) mirror = true;
        else if (!strcmp(s,"badscan")) badscan = true;
        else if (!strcmp(s,"nosave")) nosave = true;
        else if (!strcmp(s,"fail")) fail = true;
        else if (!strcmp(s,"lag")) lag = true;
        else if (!strcmp(s,"wrong")) wrong = true;
        else if (!strcmp(s,"zero")) rate = 0;
        else if (!strcmp(s,"slow")) rate = 30;
        else if (!strcmp(s,"lost")) lost = true;
        else if (!strcmp(s,"diagnostic")) {
            printf("%s\n", m.diagnostic);
            continue;
        } else if (!strcmp(s,"ok") || !strcmp(s,"stable")) {
            mirror = badscan = fail = nosave = lost = false;
            wrong = lag = lingering = pair = unlinked = badPeer = false;
            second = reverse = hostMirror = takeover = replaced = newID = inactive = false;
            unpluggedTV = originalID = false;
            tvKnown = tv4k = tv900 = otherMode = false;
            noMode = lowMode = slowMode = rejectMode = wrongMode = undoFail = false;
            layoutFail = false;
            externalRate = HZ;
            rate = HZ;
            extra = !strcmp(s,"stable") ? 2 : 1;
        } else if (*s == '+') {
            char *end;
            long n = strtol(s+1, &end, 10);
            if (*end || n < 1 || n > 86400 || t > 10000000) return 2;
            for (long j=0; j<n; ++j) act(&m, TICK, ++t);
            show(&m, t, s);
            continue;
        } else { fprintf(stderr,"未知演练参数 %s\n",s); return 2; }
        act(&m, e, t);
        show(&m, t, s);
    }
    act(&m, QUIT, t);
    return 0;
}
