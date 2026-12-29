#include "windows_input_guard.h"

#include <dwmapi.h>

#if defined(_MSC_VER)
/* DwmGetWindowAttribute lives in dwmapi.lib. The runner CMake links it, but
   the standalone Windows input test project compiles this file on its own;
   the pragma makes every MSVC consumer link it without build changes. */
#pragma comment(lib, "dwmapi.lib")
#endif

#ifndef DWMWA_CLOAKED
#define DWMWA_CLOAKED 14
#endif

static BOOL MouseButtonDown(void) {
  const int keys[] = {VK_LBUTTON, VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2};
  int i;
  for (i = 0; i < 5; ++i) {
    if ((GetAsyncKeyState(keys[i]) & 0x8000) != 0) return TRUE;
  }
  return FALSE;
}

BOOL DtvInputGuardShouldRelease(BOOL own_capture, BOOL force,
                               BOOL button_down, BOOL native_loop) {
  return own_capture && (force || (!button_down && !native_loop));
}

BOOL DtvInputGuardIsMinimizeCommand(UINT message, WPARAM wparam) {
  return message == WM_SYSCOMMAND &&
         (wparam & 0xfff0) == SC_MINIMIZE;
}

BOOL DtvWindowShouldClickThrough(BOOL is_iconic, BOOL is_visible,
                                 BOOL is_cloaked) {
  return is_iconic || !is_visible || is_cloaked;
}

BOOL DtvWindowIsCloaked(HWND window) {
  DWORD cloaked = 0;
  if (!window || !IsWindow(window)) return FALSE;
  if (FAILED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked,
                                   sizeof(cloaked)))) {
    return FALSE;
  }
  return cloaked != 0;
}

BOOL DtvInputGuardHitTestTransparent(DtvWindowsInputGuard* guard) {
  HWND window = guard->window;
  if (!window || !IsWindow(window)) return FALSE;
  if (IsIconic(window) || !IsWindowVisible(window)) return TRUE;
  // The foreground window is by definition on the active desktop and in
  // use; a stale cloaked flag must never make it unclickable. Show-desktop
  // (Win+D) and virtual-desktop switches move foreground elsewhere, so
  // cloaked click-through still applies exactly when the user cannot see
  // this window.
  if (GetForegroundWindow() == window) return FALSE;
  return DtvWindowShouldClickThrough(FALSE, TRUE,
                                     DtvWindowIsCloaked(window));
}

BOOL DtvWindowShouldRepaint(UINT message, WPARAM wparam) {
  if (message == WM_SIZE) {
    return wparam == SIZE_RESTORED || wparam == SIZE_MAXIMIZED;
  }
  if (message == WM_SHOWWINDOW) return wparam != FALSE;
  if (message == WM_SYSCOMMAND) {
    WPARAM command = wparam & 0xfff0;
    return command == SC_RESTORE || command == SC_MAXIMIZE;
  }
  return FALSE;
}

void DtvInputGuardStripClickThroughStyles(DtvWindowsInputGuard* guard) {
  HWND window;
  LONG ex_style;
  if (!guard->window || !IsWindow(guard->window)) return;
  window = guard->window;
  // Never touch styles or frame of a minimized/hidden/cloaked window:
  // SetWindowPos frame refresh on such a window can resurrect its
  // rectangle over the desktop. Hit-testing (WM_NCHITTEST ->
  // HTTRANSPARENT) already keeps the desktop clickable in that state,
  // with no extended-style toggle that could blank the Flutter surface.
  if (DtvInputGuardHitTestTransparent(guard)) return;
  ex_style = GetWindowLong(window, GWL_EXSTYLE);
  if ((ex_style & (WS_EX_TRANSPARENT | WS_EX_LAYERED)) == 0) return;
  SetWindowLong(window, GWL_EXSTYLE,
                ex_style & ~(WS_EX_TRANSPARENT | WS_EX_LAYERED));
  SetWindowPos(window, NULL, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
}

static void Release(DtvWindowsInputGuard* guard, BOOL force) {
  HWND capture;
  DWORD process = 0;
  GUITHREADINFO gui = {0};
  BOOL native_loop;
  if (!guard->window) return;
  capture = GetCapture();
  if (!capture) return;
  GetWindowThreadProcessId(capture, &process);
  gui.cbSize = sizeof(gui);
  native_loop = GetGUIThreadInfo(GetCurrentThreadId(), &gui) &&
      (gui.flags & (GUI_INMENUMODE | GUI_INMOVESIZE | GUI_POPUPMENUMODE |
                    GUI_SYSTEMMENUMODE)) != 0;
  if (DtvInputGuardShouldRelease(process == GetCurrentProcessId(), force,
                                MouseButtonDown(), native_loop)) {
    ReleaseCapture();
  }
}

void DtvInputGuardStop(DtvWindowsInputGuard* guard) {
  Release(guard, TRUE);
  if (guard->window && guard->timer) KillTimer(guard->window, guard->timer);
  guard->timer = 0;
  guard->window = NULL;
}

void DtvInputGuardStart(DtvWindowsInputGuard* guard, HWND window) {
  const UINT_PTR timer_id = 0x44545649u;  // "DTVI", private to this window.
  DtvInputGuardStop(guard);
  guard->window = window;
  // A lost button-up may leave no activation event to release capture.
  // This window-local timer keeps running while minimized; no input hook.
  guard->timer = SetTimer(window, timer_id, 100, NULL) ? timer_id : 0;
}

BOOL DtvInputGuardHandleMessage(DtvWindowsInputGuard* guard, UINT message,
                                WPARAM wparam) {
  BOOL timer = message == WM_TIMER && guard->timer && wparam == guard->timer;
  BOOL force =
      (message == WM_ACTIVATEAPP && !wparam) ||
      (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) ||
      (message == WM_NCACTIVATE && !wparam) ||
      message == WM_CANCELMODE ||
      (message == WM_SIZE && wparam == SIZE_MINIMIZED) ||
      (message == WM_SHOWWINDOW && !wparam) ||
      (message == WM_SYSCOMMAND &&
       ((wparam & 0xfff0) == SC_MINIMIZE || (wparam & 0xfff0) == SC_CLOSE));
  if (force || timer || message == WM_EXITSIZEMOVE) Release(guard, force);
  // Click-through itself needs no timer: WM_NCHITTEST evaluates the
  // window state on every click. The timer only strips leftover
  // click-through styles once the window is visible and clickable again,
  // covering state changes that arrive without a handled message.
  if (timer || force || DtvWindowShouldRepaint(message, wparam) ||
      message == WM_SIZE || message == WM_SHOWWINDOW) {
    DtvInputGuardStripClickThroughStyles(guard);
  }
  return timer;
}
