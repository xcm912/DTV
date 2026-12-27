#include "windows_input_guard.h"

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
  return timer;
}
