#ifndef RUNNER_WINDOWS_INPUT_GUARD_H_
#define RUNNER_WINDOWS_INPUT_GUARD_H_

#include <windows.h>

#ifdef __cplusplus
extern "C" {
#endif

// Capture belongs to a GUI thread, not necessarily the main owner chain.
typedef struct DtvWindowsInputGuard {
  HWND window;
  UINT_PTR timer;
} DtvWindowsInputGuard;

void DtvInputGuardStart(DtvWindowsInputGuard* guard, HWND window);
void DtvInputGuardStop(DtvWindowsInputGuard* guard);
BOOL DtvInputGuardHandleMessage(DtvWindowsInputGuard* guard, UINT message,
                                WPARAM wparam);
BOOL DtvInputGuardShouldRelease(BOOL own_capture, BOOL force,
                               BOOL button_down, BOOL native_loop);
BOOL DtvInputGuardIsMinimizeCommand(UINT message, WPARAM wparam);

// A minimized or hidden window must never intercept desktop clicks. If its
// rectangle is ever resurrected above the desktop while the Flutter surface
// is not painting (the invisible-blocker Jason reported), click-through
// extended styles keep the desktop usable until a real restore.
BOOL DtvWindowShouldClickThrough(BOOL is_iconic, BOOL is_visible);

// Restore/show transitions must repaint: a window that comes back without a
// fresh Flutter frame can sit over the desktop as a transparent rectangle.
BOOL DtvWindowShouldRepaint(UINT message, WPARAM wparam);

// Enforce the click-through invariant for the guard's current window state.
void DtvInputGuardEnforceClickThrough(DtvWindowsInputGuard* guard);

#ifdef __cplusplus
}
#endif

#endif  // RUNNER_WINDOWS_INPUT_GUARD_H_
