#ifndef MINI32_H
#define MINI32_H
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
enum { W = 1920, H = 1280, PW = W*2, PH = H*2, HZ = 60,
       MAX_SCREENS = 32, CHECK_SEC = 10, TRIAL_SEC = 45, LOGIN_SEC = 15 };

typedef struct {
    uint32_t id, vendor, model, serial;
    bool mirror, active, main;
    size_t w, h, pw, ph;
    double hz;
} Screen;
typedef struct { bool ok; unsigned n; Screen list[MAX_SCREENS]; } Snapshot;
typedef struct {
    Snapshot (*scan)(void);
    // On failure, drop() must be safe even if initialization was partial.
    uint32_t (*create)(void);
    void (*drop)(void);
    bool (*save)(bool);
} Backend;
typedef enum { IDLE, COUNTDOWN, CHECKING, TRIAL, LIVE } Phase;
typedef enum { OPEN, START, KEEP, STOP, TICK, TOGGLE, QUIT } Event;
typedef struct {
    Backend io;
    Phase phase;
    uint32_t owned;
    double deadline, problemSince;
    bool automatic, restore;
    const char *note;
    Snapshot view;
} Mini;
bool placeholder(Screen s);
bool exactSize(Screen s);
bool exactRate(Screen s);
bool allowed(Snapshot s);
void act(Mini *m, Event e, double now);
const char *phaseName(Phase p);
void formatScreen(Screen s, char *out, size_t len);

int simulate(int argc, char **argv);
#ifdef __APPLE__
int macEntry(int argc, char **argv);
#endif
#endif
