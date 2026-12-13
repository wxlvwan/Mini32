// Only included from the AppKit test. There is no link to a real mode setter.
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <IOKit/graphics/IOGraphicsTypes.h>
#include <assert.h>
#include "../src/mini.h"

static Screen panel = {.modeID=1, .w=1920, .h=1080, .pw=3840, .ph=2160, .hz=60};
static Screen low = {.modeID=2, .w=1600, .h=900, .pw=1600, .ph=900, .hz=60};
static Screen slow = {.modeID=3, .w=1600, .h=900, .pw=3200, .ph=1800, .hz=30};
static Screen fractionalMode = {.modeID=4, .w=1600, .h=900, .pw=3200, .ph=1800, .hz=59.94};
static Screen largeMode = {.modeID=5, .w=1600, .h=900, .pw=3200, .ph=1800, .hz=60};
static Screen *currentMode = &panel;
static int retained, writes, queries;
static bool noGUI, interlaced, onlyExpanded, reject, partial, badRead, moved;
static CGDisplayModeRef retainStub(Screen *mode) {
    ++retained;
    return (CGDisplayModeRef)mode;
}
static void releaseStub(CGDisplayModeRef mode) {
    assert(mode && retained > 0);
    --retained;
}
static CFArrayRef listStub(CGDirectDisplayID did, CFDictionaryRef options) {
    assert(did == 3);
    ++queries;
    const void *modes[] = {&panel, &low, &slow, &fractionalMode, &largeMode};
    return CFArrayCreate(NULL, modes, !options && onlyExpanded ? 3 : 5, NULL);
}
static CGError setStub(CGDirectDisplayID did, CGDisplayModeRef mode, CFDictionaryRef options) {
    assert(did == 3 && !moved && options == NULL);
    assert((Screen *)mode == &panel || (Screen *)mode == &largeMode);
    ++writes;
    if (reject) return kCGErrorFailure;
    currentMode = (Screen *)mode;
    if (currentMode == &largeMode && badRead) currentMode = &low;
    if (currentMode == &largeMode && partial) return kCGErrorFailure;
    return kCGErrorSuccess;
}
static CGError onlineStub(uint32_t max, CGDirectDisplayID *ids, uint32_t *n) {
    assert(max > 0);
    *n = 1;
    ids[0] = 3;
    return kCGErrorSuccess;
}
#define CGGetOnlineDisplayList onlineStub
#define CGDisplayVendorNumber(d) 0x20a3
#define CGDisplayModelNumber(d) (moved ? 48 : 47)
#define CGDisplaySerialNumber(d) 0
#define CGDisplayIsBuiltin(d) false
#define CGDisplayIsInHWMirrorSet(d) false
#define CGDisplayIsInMirrorSet(d) false
#define CGDisplayIsMain(d) true
#define CGDisplayMirrorsDisplay(d) 0
#define CGDisplayPrimaryDisplay(d) 0
#define CGDisplayIsActive(d) true
#define CGDisplayCopyDisplayMode(d) retainStub(currentMode)
#define CGDisplayCopyAllDisplayModes listStub
#define CGDisplayModeGetWidth(m) (((Screen *)(m))->w)
#define CGDisplayModeGetHeight(m) (((Screen *)(m))->h)
#define CGDisplayModeGetPixelWidth(m) (((Screen *)(m))->pw)
#define CGDisplayModeGetPixelHeight(m) (((Screen *)(m))->ph)
#define CGDisplayModeGetRefreshRate(m) (((Screen *)(m))->hz)
#define CGDisplayModeGetIODisplayModeID(m) (((Screen *)(m))->modeID)
#define CGDisplayModeIsUsableForDesktopGUI(m) (!noGUI)
#define CGDisplayModeGetIOFlags(m) (interlaced ? kDisplayModeInterlacedFlag : 0)
#define CGDisplayModeRetain(m) retainStub((Screen *)(m))
#define CGDisplayModeRelease releaseStub
#define CGDisplaySetDisplayMode setStub
static int registeredReconfigCallbacks;
static CGError registerReconfigStub(CGDisplayReconfigurationCallBack callback, void *userInfo) {
    assert(callback && userInfo);
    ++registeredReconfigCallbacks;
    return kCGErrorSuccess;
}
static CGError removeReconfigStub(CGDisplayReconfigurationCallBack callback, void *userInfo) {
    assert(callback && userInfo && registeredReconfigCallbacks > 0);
    --registeredReconfigCallbacks;
    return kCGErrorSuccess;
}
#define CGDisplayRegisterReconfigurationCallback registerReconfigStub
#define CGDisplayRemoveReconfigurationCallback removeReconfigStub
