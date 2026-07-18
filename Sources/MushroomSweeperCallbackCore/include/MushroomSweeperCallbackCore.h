#ifndef MUSHROOM_SWEEPER_CALLBACK_CORE_H
#define MUSHROOM_SWEEPER_CALLBACK_CORE_H

#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct MSCursorCallbackContext MSCursorCallbackContext;
typedef struct MSClickCallbackContext MSClickCallbackContext;
typedef struct MSObservationCallbackContext MSObservationCallbackContext;

typedef enum {
    MSTapStateUninstalled = 0,
    MSTapStateEnabled = 1,
    MSTapStateDisabled = 2,
    MSTapStateFailed = 3,
} MSTapState;

MSCursorCallbackContext *MSCursorContextCreate(int notificationWriteFD);
void MSCursorContextDestroy(MSCursorCallbackContext *context);
bool MSCursorContextInstallTap(MSCursorCallbackContext *context);
void MSCursorContextInvalidateTap(MSCursorCallbackContext *context);
bool MSCursorContextReenableTap(MSCursorCallbackContext *context);
bool MSCursorContextTapIsEnabled(const MSCursorCallbackContext *context);
bool MSCursorContextBeginTwoSeconds(MSCursorCallbackContext *context);
void MSCursorContextEnd(MSCursorCallbackContext *context);
void MSCursorContextSetTapState(MSCursorCallbackContext *context, MSTapState state);
MSTapState MSCursorContextTapState(const MSCursorCallbackContext *context);
uint64_t MSCursorContextDisableSequence(const MSCursorCallbackContext *context);
bool MSCursorContextIsSuppressing(const MSCursorCallbackContext *context);
uint64_t MSCursorContextDeadline(const MSCursorCallbackContext *context);
typedef struct {
    bool activeCallbackSuppressed;
    bool idleCallbackPassed;
    uint32_t iterations;
    uint64_t totalNanoseconds;
    uint64_t maximumNanoseconds;
} MSCursorCallbackDiagnostic;
bool MSCursorRunCallbackDiagnostic(uint32_t iterations, MSCursorCallbackDiagnostic *diagnostic);
bool MSCursorRunDisableInterleaveDiagnostic(void);
CGEventRef MSCursorEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo);

MSClickCallbackContext *MSClickContextCreate(int notificationWriteFD);
void MSClickContextDestroy(MSClickCallbackContext *context);
bool MSClickContextInstallTap(MSClickCallbackContext *context);
void MSClickContextInvalidateTap(MSClickCallbackContext *context);
bool MSClickContextTapIsEnabled(const MSClickCallbackContext *context);
void MSClickContextArm(MSClickCallbackContext *context, double x, double y, double width, double height);
void MSClickContextDisarm(MSClickCallbackContext *context);
bool MSClickContextIsArmed(const MSClickCallbackContext *context);
uint64_t MSClickContextActionSequence(const MSClickCallbackContext *context);
uint64_t MSClickContextDisableSequence(const MSClickCallbackContext *context);
CGEventRef MSClickEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo);
bool MSClickRunDisableBeforeDownDiagnostic(void);
bool MSClickRunDisableBetweenPairDiagnostic(void);

MSObservationCallbackContext *MSObservationContextCreate(void);
void MSObservationContextDestroy(MSObservationCallbackContext *context);
bool MSObservationContextInstallTap(MSObservationCallbackContext *context);
void MSObservationContextInvalidateTap(MSObservationCallbackContext *context);
bool MSObservationContextTapIsEnabled(const MSObservationCallbackContext *context);
uint64_t MSObservationContextSampleCount(const MSObservationCallbackContext *context);
CGEventRef MSObservationEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo);

#endif
