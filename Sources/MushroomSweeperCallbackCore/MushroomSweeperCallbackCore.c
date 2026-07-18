#include "MushroomSweeperCallbackCore.h"

#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>

struct MSCursorCallbackContext {
    /* 0 is idle; a nonzero absolute deadline is the complete active state. */
    _Atomic uint64_t deadline;
    _Atomic int tapState;
    _Atomic uint64_t disableSequence;
    int notificationWriteFD;
    CFMachPortRef tap;
    CFRunLoopSourceRef source;
};

struct MSClickCallbackContext {
    _Atomic int phase; /* 0=disarmed, 1=awaiting down, 2=awaiting paired up */
    _Atomic uint64_t actionSequence;
    _Atomic uint64_t disableSequence;
    _Atomic double x;
    _Atomic double y;
    _Atomic double width;
    _Atomic double height;
    int notificationWriteFD;
    CFMachPortRef tap;
    CFRunLoopSourceRef source;
};

struct MSObservationCallbackContext {
    _Atomic uint64_t sampleCount;
    CFMachPortRef tap;
    CFRunLoopSourceRef source;
};

static uint64_t MSTwoSecondsInAbsoluteTime(void) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    __uint128_t nanoseconds = 2000000000ULL;
    return (uint64_t)((nanoseconds * info.denom) / info.numer);
}

static uint64_t MSAbsoluteToNanoseconds(uint64_t absolute) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    __uint128_t value = (__uint128_t)absolute * info.numer;
    return (uint64_t)(value / info.denom);
}

static void MSNotify(int fd, uint8_t value) {
    if (fd >= 0) { (void)write(fd, &value, sizeof(value)); }
}

MSCursorCallbackContext *MSCursorContextCreate(int fd) {
    MSCursorCallbackContext *context = calloc(1, sizeof(*context));
    if (!context) return NULL;
    atomic_init(&context->deadline, 0);
    atomic_init(&context->tapState, MSTapStateUninstalled);
    atomic_init(&context->disableSequence, 0);
    context->notificationWriteFD = fd;
    return context;
}

void MSCursorContextInvalidateTap(MSCursorCallbackContext *context) {
    if (!context) return;
    if (context->tap) { CGEventTapEnable(context->tap, false); CFMachPortInvalidate(context->tap); }
    if (context->source) { CFRunLoopRemoveSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes); CFRelease(context->source); }
    if (context->tap) CFRelease(context->tap);
    context->tap = NULL; context->source = NULL;
    atomic_store_explicit(&context->tapState, MSTapStateUninstalled, memory_order_release);
}
void MSCursorContextDestroy(MSCursorCallbackContext *context) { if (context) { MSCursorContextInvalidateTap(context); free(context); } }
bool MSCursorContextInstallTap(MSCursorCallbackContext *context) {
    if (!context) return false;
    CGEventMask mask = CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDragged) |
        CGEventMaskBit(kCGEventRightMouseDragged) | CGEventMaskBit(kCGEventOtherMouseDragged);
    context->tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, MSCursorEventTapCallback, context);
    if (!context->tap) { atomic_store(&context->tapState, MSTapStateFailed); return false; }
    context->source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, context->tap, 0);
    if (!context->source) { MSCursorContextInvalidateTap(context); atomic_store(&context->tapState, MSTapStateFailed); return false; }
    CFRunLoopAddSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes);
    CGEventTapEnable(context->tap, true);
    bool enabled = CGEventTapIsEnabled(context->tap);
    atomic_store(&context->tapState, enabled ? MSTapStateEnabled : MSTapStateFailed);
    return enabled;
}
bool MSCursorContextReenableTap(MSCursorCallbackContext *context) {
    if (!context || !context->tap) return false;
    CGEventTapEnable(context->tap, true);
    bool enabled = CGEventTapIsEnabled(context->tap);
    atomic_store(&context->tapState, enabled ? MSTapStateEnabled : MSTapStateFailed);
    return enabled;
}
bool MSCursorContextTapIsEnabled(const MSCursorCallbackContext *context) { return context && context->tap && CGEventTapIsEnabled(context->tap); }

static bool MSCursorContextBegin(MSCursorCallbackContext *context, bool forceDisableAfterCAS) {
    if (!context || atomic_load_explicit(&context->tapState, memory_order_acquire) != MSTapStateEnabled) return false;
    const uint64_t candidate = mach_continuous_time() + MSTwoSecondsInAbsoluteTime();
    uint64_t expected = 0;
    if (!atomic_compare_exchange_strong_explicit(&context->deadline, &expected, candidate, memory_order_acq_rel, memory_order_acquire)) return false;
    if (forceDisableAfterCAS) atomic_store_explicit(&context->tapState, MSTapStateDisabled, memory_order_release);
    if (atomic_load_explicit(&context->tapState, memory_order_acquire) != MSTapStateEnabled) {
        expected = candidate;
        (void)atomic_compare_exchange_strong_explicit(&context->deadline, &expected, 0, memory_order_acq_rel, memory_order_acquire);
        return false;
    }
    return true;
}

bool MSCursorContextBeginTwoSeconds(MSCursorCallbackContext *context) { return MSCursorContextBegin(context, false); }

void MSCursorContextEnd(MSCursorCallbackContext *context) {
    if (context) atomic_store_explicit(&context->deadline, 0, memory_order_release);
}

void MSCursorContextSetTapState(MSCursorCallbackContext *context, MSTapState state) {
    if (context) atomic_store_explicit(&context->tapState, state, memory_order_release);
}

MSTapState MSCursorContextTapState(const MSCursorCallbackContext *context) {
    return context ? (MSTapState)atomic_load_explicit(&context->tapState, memory_order_acquire) : MSTapStateFailed;
}

uint64_t MSCursorContextDisableSequence(const MSCursorCallbackContext *context) {
    return context ? atomic_load_explicit(&context->disableSequence, memory_order_acquire) : 0;
}

bool MSCursorContextIsSuppressing(const MSCursorCallbackContext *context) {
    return context && atomic_load_explicit(&context->deadline, memory_order_acquire) != 0;
}
uint64_t MSCursorContextDeadline(const MSCursorCallbackContext *context) {
    return context ? atomic_load_explicit(&context->deadline, memory_order_acquire) : 0;
}

CGEventRef MSCursorEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    (void)proxy;
    MSCursorCallbackContext *context = userInfo;
    if (!context) return event;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        atomic_store_explicit(&context->deadline, 0, memory_order_release);
        atomic_store_explicit(&context->tapState, MSTapStateDisabled, memory_order_release);
        atomic_fetch_add_explicit(&context->disableSequence, 1, memory_order_acq_rel);
        MSNotify(context->notificationWriteFD, 1);
        return event;
    }
    if (type != kCGEventMouseMoved && type != kCGEventLeftMouseDragged &&
        type != kCGEventRightMouseDragged && type != kCGEventOtherMouseDragged) return event;
    const uint64_t deadline = atomic_load_explicit(&context->deadline, memory_order_acquire);
    if (deadline == 0) return event;
    if (mach_continuous_time() >= deadline) {
        uint64_t expected = deadline;
        (void)atomic_compare_exchange_strong_explicit(&context->deadline, &expected, 0, memory_order_acq_rel, memory_order_acquire);
        return event;
    }
    return NULL;
}

MSClickCallbackContext *MSClickContextCreate(int fd) {
    MSClickCallbackContext *context = calloc(1, sizeof(*context));
    if (!context) return NULL;
    atomic_init(&context->phase, 0);
    atomic_init(&context->actionSequence, 0);
    atomic_init(&context->disableSequence, 0);
    atomic_init(&context->x, 0); atomic_init(&context->y, 0);
    atomic_init(&context->width, 0); atomic_init(&context->height, 0);
    context->notificationWriteFD = fd;
    return context;
}

void MSClickContextInvalidateTap(MSClickCallbackContext *context) {
    if (!context) return;
    if (context->tap) { CGEventTapEnable(context->tap, false); CFMachPortInvalidate(context->tap); }
    if (context->source) { CFRunLoopRemoveSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes); CFRelease(context->source); }
    if (context->tap) CFRelease(context->tap);
    context->tap = NULL; context->source = NULL;
}
void MSClickContextDestroy(MSClickCallbackContext *context) { if (context) { MSClickContextInvalidateTap(context); free(context); } }
bool MSClickContextInstallTap(MSClickCallbackContext *context) {
    if (!context) return false;
    CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp);
    context->tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, MSClickEventTapCallback, context);
    if (!context->tap) return false;
    context->source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, context->tap, 0);
    if (!context->source) { MSClickContextInvalidateTap(context); return false; }
    CFRunLoopAddSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes);
    CGEventTapEnable(context->tap, true);
    return CGEventTapIsEnabled(context->tap);
}
bool MSClickContextTapIsEnabled(const MSClickCallbackContext *context) { return context && context->tap && CGEventTapIsEnabled(context->tap); }

void MSClickContextArm(MSClickCallbackContext *context, double x, double y, double width, double height) {
    if (!context) return;
    atomic_store_explicit(&context->x, x, memory_order_relaxed);
    atomic_store_explicit(&context->y, y, memory_order_relaxed);
    atomic_store_explicit(&context->width, width, memory_order_relaxed);
    atomic_store_explicit(&context->height, height, memory_order_relaxed);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
}

void MSClickContextDisarm(MSClickCallbackContext *context) { if (context) atomic_store_explicit(&context->phase, 0, memory_order_release); }
bool MSClickContextIsArmed(const MSClickCallbackContext *context) { return context && atomic_load_explicit(&context->phase, memory_order_acquire) != 0; }
uint64_t MSClickContextActionSequence(const MSClickCallbackContext *context) { return context ? atomic_load_explicit(&context->actionSequence, memory_order_acquire) : 0; }
uint64_t MSClickContextDisableSequence(const MSClickCallbackContext *context) { return context ? atomic_load_explicit(&context->disableSequence, memory_order_acquire) : 0; }

CGEventRef MSClickEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    (void)proxy;
    MSClickCallbackContext *context = userInfo;
    if (!context) return event;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        atomic_store_explicit(&context->phase, 0, memory_order_release);
        atomic_fetch_add_explicit(&context->disableSequence, 1, memory_order_acq_rel);
        MSNotify(context->notificationWriteFD, 3);
        return event;
    }
    int phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    if (type == kCGEventLeftMouseDown && phase == 1) {
        CGPoint point = CGEventGetLocation(event);
        double x = atomic_load_explicit(&context->x, memory_order_relaxed);
        double y = atomic_load_explicit(&context->y, memory_order_relaxed);
        double width = atomic_load_explicit(&context->width, memory_order_relaxed);
        double height = atomic_load_explicit(&context->height, memory_order_relaxed);
        if (point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height) {
            atomic_store_explicit(&context->phase, 2, memory_order_release);
            return NULL;
        }
    } else if (type == kCGEventLeftMouseUp && phase == 2) {
        atomic_store_explicit(&context->phase, 0, memory_order_release);
        atomic_fetch_add_explicit(&context->actionSequence, 1, memory_order_acq_rel);
        MSNotify(context->notificationWriteFD, 2);
        return NULL;
    }
    return event;
}

bool MSCursorRunCallbackDiagnostic(uint32_t iterations, MSCursorCallbackDiagnostic *diagnostic) {
    if (!diagnostic || iterations == 0) return false;
    *diagnostic = (MSCursorCallbackDiagnostic){0};
    MSCursorCallbackContext *context = MSCursorContextCreate(-1);
    if (!context) return false;
    MSCursorContextSetTapState(context, MSTapStateEnabled);
    CGEventRef event = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, CGPointZero, kCGMouseButtonLeft);
    if (!event || !MSCursorContextBeginTwoSeconds(context)) { if (event) CFRelease(event); MSCursorContextDestroy(context); return false; }
    CGEventRef activeResult = MSCursorEventTapCallback(NULL, kCGEventMouseMoved, event, context);
    diagnostic->activeCallbackSuppressed = activeResult == NULL;
    uint64_t total = 0, maximum = 0;
    for (uint32_t i = 0; i < iterations; i++) {
        uint64_t start = mach_continuous_time();
        (void)MSCursorEventTapCallback(NULL, kCGEventMouseMoved, event, context);
        uint64_t elapsed = mach_continuous_time() - start;
        total += elapsed;
        if (elapsed > maximum) maximum = elapsed;
    }
    MSCursorContextEnd(context);
    diagnostic->idleCallbackPassed = MSCursorEventTapCallback(NULL, kCGEventMouseMoved, event, context) == event;
    diagnostic->iterations = iterations;
    diagnostic->totalNanoseconds = MSAbsoluteToNanoseconds(total);
    diagnostic->maximumNanoseconds = MSAbsoluteToNanoseconds(maximum);
    CFRelease(event);
    MSCursorContextDestroy(context);
    return diagnostic->activeCallbackSuppressed && diagnostic->idleCallbackPassed;
}

bool MSCursorRunDisableInterleaveDiagnostic(void) {
    MSCursorCallbackContext *context = MSCursorContextCreate(-1);
    if (!context) return false;
    MSCursorContextSetTapState(context, MSTapStateEnabled);
    bool began = MSCursorContextBegin(context, true);
    bool result = !began && MSCursorContextTapState(context) == MSTapStateDisabled &&
        MSCursorContextDeadline(context) == 0 && !MSCursorContextIsSuppressing(context);
    MSCursorContextDestroy(context);
    return result;
}

bool MSClickRunDisableBeforeDownDiagnostic(void) {
    MSClickCallbackContext *context = MSClickContextCreate(-1);
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointMake(5, 5), kCGMouseButtonLeft);
    if (!context || !down) { if (context) MSClickContextDestroy(context); if (down) CFRelease(down); return false; }
    MSClickContextArm(context, 0, 0, 10, 10);
    (void)MSClickEventTapCallback(NULL, kCGEventTapDisabledByTimeout, down, context);
    bool passed = MSClickEventTapCallback(NULL, kCGEventLeftMouseDown, down, context) == down;
    bool result = passed && !MSClickContextIsArmed(context) && MSClickContextActionSequence(context) == 0 && MSClickContextDisableSequence(context) == 1;
    CFRelease(down); MSClickContextDestroy(context); return result;
}

bool MSClickRunDisableBetweenPairDiagnostic(void) {
    MSClickCallbackContext *context = MSClickContextCreate(-1);
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointMake(5, 5), kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, CGPointMake(5, 5), kCGMouseButtonLeft);
    if (!context || !down || !up) { if (context) MSClickContextDestroy(context); if (down) CFRelease(down); if (up) CFRelease(up); return false; }
    MSClickContextArm(context, 0, 0, 10, 10);
    bool downConsumed = MSClickEventTapCallback(NULL, kCGEventLeftMouseDown, down, context) == NULL;
    (void)MSClickEventTapCallback(NULL, kCGEventTapDisabledByUserInput, up, context);
    bool upPassed = MSClickEventTapCallback(NULL, kCGEventLeftMouseUp, up, context) == up;
    bool result = downConsumed && upPassed && !MSClickContextIsArmed(context) && MSClickContextActionSequence(context) == 0 && MSClickContextDisableSequence(context) == 1;
    CFRelease(down); CFRelease(up); MSClickContextDestroy(context); return result;
}

MSObservationCallbackContext *MSObservationContextCreate(void) {
    MSObservationCallbackContext *context = calloc(1, sizeof(*context));
    if (context) atomic_init(&context->sampleCount, 0);
    return context;
}
void MSObservationContextInvalidateTap(MSObservationCallbackContext *context) {
    if (!context) return;
    if (context->tap) { CGEventTapEnable(context->tap, false); CFMachPortInvalidate(context->tap); }
    if (context->source) { CFRunLoopRemoveSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes); CFRelease(context->source); }
    if (context->tap) CFRelease(context->tap);
    context->tap = NULL; context->source = NULL;
}
void MSObservationContextDestroy(MSObservationCallbackContext *context) { if (context) { MSObservationContextInvalidateTap(context); free(context); } }
bool MSObservationContextInstallTap(MSObservationCallbackContext *context) {
    if (!context) return false;
    context->tap = CGEventTapCreate(kCGSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
        CGEventMaskBit(kCGEventMouseMoved), MSObservationEventTapCallback, context);
    if (!context->tap) return false;
    context->source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, context->tap, 0);
    if (!context->source) { MSObservationContextInvalidateTap(context); return false; }
    CFRunLoopAddSource(CFRunLoopGetMain(), context->source, kCFRunLoopCommonModes);
    CGEventTapEnable(context->tap, true);
    return CGEventTapIsEnabled(context->tap);
}
bool MSObservationContextTapIsEnabled(const MSObservationCallbackContext *context) { return context && context->tap && CGEventTapIsEnabled(context->tap); }
uint64_t MSObservationContextSampleCount(const MSObservationCallbackContext *context) { return context ? atomic_load_explicit(&context->sampleCount, memory_order_acquire) : 0; }
CGEventRef MSObservationEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    (void)proxy; (void)type;
    MSObservationCallbackContext *context = userInfo;
    if (context) atomic_fetch_add_explicit(&context->sampleCount, 1, memory_order_relaxed);
    return event;
}
