#ifndef MINI32_H
#define MINI32_H
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
enum { SCALE = 2, HZ = 60,
       MAX_SCREENS = 32, CHECK_SEC = 10, SETTLE_SEC = 3, TRIAL_SEC = 45, LOGIN_SEC = 15,
       HOST_STABLE_SEC = 3, HOST_TIMEOUT_SEC = 10,
       RESTORE_CAP = 64, MINI_VENDOR = 0x4d32 };

// Each size has its own verification and restore key. Menu order is independent of ID.
typedef enum {
    PROFILE_IPAD, PROFILE_HUAWEI, PROFILE_SHENZHOU, PROFILE_SHENZHOU_900,
    PROFILE_IPAD_900, PROFILE_HUAWEI_1064, PROFILE_COUNT
} ProfileID;
typedef struct {
    const char *key, *name;
    unsigned w, h, number;
} Profile;
extern const Profile profiles[PROFILE_COUNT];
bool profileForKey(const char *key, size_t len, ProfileID *id);

// The login item is independent of the virtual display restore preference.
typedef enum { LOGIN_OFF, LOGIN_ON, LOGIN_PENDING, LOGIN_UNAVAILABLE } LoginStatus;
typedef enum { LOGIN_REFRESH, LOGIN_ENABLE, LOGIN_DISABLE, LOGIN_SETTINGS } LoginAction;
LoginAction loginClick(LoginStatus shown, LoginStatus current);

typedef struct {
    uint32_t id, vendor, model, serial, mirrorOf;
    bool mirror, active, main;
    size_t w, h, pw, ph;
    double hz;
    int32_t modeID; // CoreGraphics mode identifier, never persisted.
    bool hisense;
} Screen;
typedef struct { bool ok; unsigned n; Screen list[MAX_SCREENS]; } Snapshot;
// saved is an opaque, retained mode reference, never a display object.
typedef struct {
    void *saved;
    Screen target;
    // Hardware disappeared. Release the mode handle without writing to any screen.
    void (*discard)(void *saved);
} ModeChange;
typedef enum { UNDO_UNSAFE, UNDO_ALREADY, UNDO_APPLY } UndoAction;
typedef struct {
    Snapshot (*scan)(void);
    // On failure, drop() must be safe even if initialization was partial.
    uint32_t (*create)(ProfileID, Screen host, const char **error);
    void (*drop)(void);
    bool (*save)(bool, ProfileID, Screen host, bool mirrored);
    // NULL means success. Even a failed switch can leave a mode to unwind.
    const char *(*changeMode)(Screen host, ProfileID id, ModeChange *change);
    // Consume the saved reference on every path, including unplug or timeout.
    const char *(*restoreMode)(Screen host, const ModeChange *change, bool immediate);
    bool (*saveHotplug)(bool enabled);
    // Optional. Only for session-verified Hisense + this process's virtual display.
    // virtualMain: Shenzhou keeps the virtual display as main; tablets keep Hisense as main.
    // NULL means success. At most one successful write per ownership; undo before drop.
    const char *(*setLayout)(Screen host, uint32_t owned, bool mirror, bool virtualMain);
    const char *(*undoLayout)(Screen host, uint32_t owned);
} Backend;
typedef enum { IDLE, COUNTDOWN, SWITCHING, CHECKING, TRIAL, LIVE, STABILIZING, DIRECT, MODE_CHECK, MODE_TRIAL, UNPLUG_WAIT, REPLUG_WAIT, TV_ONLY } Phase;
typedef enum { OPEN, KEEP, STOP, TICK, TOGGLE, QUIT, COEXIST, HOTPLUG } Event;
typedef struct {
    Backend io;
    Phase phase;
    ProfileID profile;
    // Zero vendor means headless. The main display is observed, never owned.
    Screen host;
    ModeChange change;
    uint32_t owned, retiring;
    double deadline, problemSince, settleUntil;
    // Wall time alone is not evidence of stability (e.g. sleep, a stalled UI).
    double stableSince, lastSample;
    unsigned stableSamples;
    bool automatic, restore, resumeRestore;
    // The opt-in survives stop. The current handoff and TV identity do not.
    bool hotplug, takeover;
    Screen linkedTV, sampleMode;
    // Observed layout after verification. wantMirror is the session target for Hisense.
    bool mirrored;
    // Default false = extend. Survives stop; not persisted. Enforced for Hisense + virtual.
    bool wantMirror;
    // True after a successful setLayout for the current owned display.
    bool layoutApplied;
    bool confirmed[PROFILE_COUNT][2];
    const char *note;
    Snapshot view;
    // Captured before releasing our object. Never written to the restore file.
    char diagnostic[2048];
} Mini;
bool placeholder(Screen s);
bool exactSize(Screen s, ProfileID id);
bool exactRate(Screen s);
bool allowed(Snapshot s);
bool canCreate(const Snapshot *v, Screen host);
bool canSubmit(const Snapshot *v, Screen original, ProfileID id);
bool directOnly(Screen original, ProfileID id);
bool canChangeMode(const Snapshot *v, Screen original, ProfileID id);
int modeScore(Screen option, ProfileID id, bool usable, bool interlaced, double originalHz);
UndoAction undoAction(const Snapshot *v, Screen original, const ModeChange *change, bool immediate);
bool canToggleCoexist(const Mini *m);
bool canToggleRestore(const Mini *m);
bool canChooseLayout(const Mini *m);
void chooseLayout(Mini *m, bool mirror, double now);
bool encodeRestore(char out[RESTORE_CAP], ProfileID id, Screen host, bool mirrored);
bool decodeRestore(const char *key, size_t len, ProfileID *id, Screen *host, bool *mirrored);
bool canSelect(const Mini *m, ProfileID id);
void selectProfile(Mini *m, ProfileID id, double now);
void act(Mini *m, Event e, double now);
const char *phaseName(Phase p);
void formatScreen(Screen s, char *out, size_t len);

int simulate(int argc, char **argv);
#ifdef __APPLE__
int macEntry(int argc, char **argv);
#endif
#endif
