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

// A window the user cannot see must never intercept desktop clicks. That
// covers minimized and hidden windows, and also cloaked ones: show-desktop
// (Win+D) and virtual-desktop switches cloak a window while
// IsWindowVisible stays TRUE and IsIconic stays FALSE, which the previous
// iconic/hidden-only check missed when the blocker recurred in use.
BOOL DtvWindowShouldClickThrough(BOOL is_iconic, BOOL is_visible,
                                 BOOL is_cloaked);

// TRUE when DWM reports the window cloaked (not composited on screen).
BOOL DtvWindowIsCloaked(HWND window);

// TRUE when hit-testing must pass through this window right now. Evaluated
// on every WM_NCHITTEST, so it cannot go stale the way a style toggled by
// a 100 ms timer can when the UI thread is busy playing video.
BOOL DtvInputGuardHitTestTransparent(DtvWindowsInputGuard* guard);

// Restore/show transitions must repaint: a window that comes back without a
// fresh Flutter frame can sit over the desktop as a transparent rectangle.
BOOL DtvWindowShouldRepaint(UINT message, WPARAM wparam);

// Remove any leftover WS_EX_TRANSPARENT/WS_EX_LAYERED click-through styles
// while the window is meant to be visible and clickable. The guard no
// longer adds those styles: toggling WS_EX_LAYERED on the Flutter window
// (plus SetWindowPos frame refresh on a minimized window) is itself a
// suspect for manufacturing the blank, click-blocking surface, so
// click-through is enforced by hit-testing instead of extended styles.
void DtvInputGuardStripClickThroughStyles(DtvWindowsInputGuard* guard);

#ifdef __cplusplus
}
#endif

#endif  // RUNNER_WINDOWS_INPUT_GUARD_H_
