#include "../src/mini.h"
#include <assert.h>
#include <stdio.h>

static Snapshot frame;
static bool allocated, pref;
static unsigned creates, releases;
static Snapshot readFrame(void) { return frame; }
static uint32_t makeScreen(void) {
    assert(!allocated && !pref && allowed(frame));
    allocated = true;
    ++creates;
    return 88;
}
static void releaseScreen(void) {
    assert(allocated);
    allocated = false;
    ++releases;
}
static bool writePref(bool p) { pref = p; return true; }
static uint32_t rng = 42;
static uint32_t randomBits(void) { return rng = rng * 1664525U + 1013904223U; }
int main(void) {
    const Screen fallback = {.id=1, .vendor=0x756e6b6e, .model=0x76697274};
    const Screen own = {.id=88, .active=true, .main=true, .w=1920, .h=1280,
                        .pw=3840, .ph=2560, .hz=59.94};
    assert(exactSize(own) && exactRate(own));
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
    Mini m = {.io={readFrame,makeScreen,releaseScreen,writePref}};
    act(&m, OPEN, 0);
    double t = 0;
    for (int step=0; step<100000; ++step) {
        t += (randomBits() >> 27) / 3.0;
        frame = (Snapshot){.ok=true,.n=1,.list={allocated ? own : fallback}};
        unsigned fault = randomBits() >> 28;
        switch(fault) {
            case 0: frame.ok = false; break;
            case 1: frame.list[0].mirror = true; break;
            case 2: frame.list[frame.n++] = (Screen){.id=33,.vendor=99}; break;
            case 3: frame.list[0].active = false; break;
            case 4: frame.list[0].hz = 30; break;
            case 5: frame.list[0].main = false; break;
            case 6: frame.list[0].ph = 1280; break;
            case 7: frame.n = 0; break;
            default: break;
        }
        Event events[] = {START, START, KEEP, TOGGLE, TICK, TICK, STOP, QUIT};
        Event e = events[randomBits() >> 29];
        bool had = allocated;
        unsigned before = creates;
        act(&m,e,t);
        if (e == QUIT) act(&m,OPEN,t);
        assert(m.restore == pref);
        assert(!!m.owned == allocated);
        assert((m.phase == TRIAL || m.phase == CHECKING || m.phase == LIVE) == allocated);
        assert(creates == releases + (unsigned)allocated);
        if (had || !allowed(frame)) assert(creates == before);
        if (fault == 1 || fault == 2 || e == STOP || e == QUIT) assert(!allocated);
        if (e == STOP) assert(!pref);
        if (m.phase == LIVE && m.problemSince < 0) {
            assert(frame.ok && frame.n == 1 && frame.list[0].id == 88);
            assert(exactSize(frame.list[0]) && exactRate(frame.list[0]));
            assert(frame.list[0].active && frame.list[0].main);
        }
    }
    act(&m,QUIT,t);
    assert(creates == releases && creates > 1000);
    printf("PASS 100000 simulated events, %u balanced acquisitions/releases\n", creates);
}
