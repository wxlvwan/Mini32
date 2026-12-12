#include "mini.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool held, fail, badscan, disk, nosave, lost, mirror;
static unsigned creates, drops;
static int extra = 1;
static Screen target = { .id=32, .active=true, .main=true, .w=W, .h=H,
                         .pw=PW, .ph=PH, .hz=HZ };
static Snapshot scan(void) {
    Snapshot v = {.ok=!badscan};
    if (held && !lost) {
        target.mirror = mirror;
        v.list[v.n++] = target;
    }
    if (extra > 1 || (extra == 1 && !held))
        v.list[v.n++] = (Screen){.id=9, .active=true, .main=!held,
            .vendor=extra == 1 ? 0x756e6b6e : 42,
            .model=extra == 1 ? 0x76697274 : (extra == 2 ? 123 : 0x76697274),
            .w=1920, .h=1080, .pw=1920, .ph=1080, .hz=60};
    return v;
}
static uint32_t create(void) {
    if (held) abort();
    held = true;
    creates++;
    return fail ? 0 : target.id;
}
static void drop(void) { if (!held) abort(); held = false; drops++; }
static bool save(bool b) { if (nosave) return false; disk = b; return true; }
static Mini fresh(void) {
    return (Mini){.io={scan,create,drop,save},.restore=disk};
}
static void show(Mini *m, int t, const char *arg) {
    char str[256] = "—";
    if (m->view.ok && m->view.n) formatScreen(m->view.list[0], str, sizeof str);
    printf("模拟 t=%d %s %s owned=%u created=%u dropped=%u restore=%d | %s | %s\n",
           t, arg, phaseName(m->phase), m->owned, creates, drops, disk, m->note, str);
    if (!!m->owned != held || creates != drops + (unsigned)held || disk != m->restore) abort();
}
int simulate(int argc, char **argv) {
    Mini m = fresh();
    int t = 0;
    act(&m, OPEN, t);
    show(&m, t, "open");
    for (int i=0; i<argc; ++i) {
        const char *s = argv[i];
        Event e = TICK;
        if (!strcmp(s,"start")) e = START;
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
        else if (!strcmp(s,"mirror")) mirror = true;
        else if (!strcmp(s,"badscan")) badscan = true;
        else if (!strcmp(s,"nosave")) nosave = true;
        else if (!strcmp(s,"fail")) fail = true;
        else if (!strcmp(s,"wrong")) target.pw = W;
        else if (!strcmp(s,"zero")) target.hz = 0;
        else if (!strcmp(s,"slow")) target.hz = 30;
        else if (!strcmp(s,"lost")) lost = true;
        else if (!strcmp(s,"ok")) {
            mirror = badscan = fail = nosave = lost = false;
            target.pw = PW;
            target.hz = HZ;
            extra = 1;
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
