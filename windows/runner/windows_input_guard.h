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

#ifdef __cplusplus
}
#endif

#endif  // RUNNER_WINDOWS_INPUT_GUARD_H_
