#include "../windows/runner/windows_input_guard.h"
#include <dwmapi.h>
#include <stdio.h>

#ifndef DWMWA_CLOAKED
#define DWMWA_CLOAKED 14
#endif

static int passed = 0;
static int failed = 0;
static DtvWindowsInputGuard guard = {0};

static void Check(BOOL value, const char* name) {
  printf("%s: %s\n", value ? "PASS" : "FAIL", name);
  if (value) ++passed; else ++failed;
}

static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (DtvInputGuardHandleMessage(&guard, message, wparam)) return 0;
  return DefWindowProc(hwnd, message, wparam, lparam);
}

static void Pump(int milliseconds) {
  ULONGLONG until = GetTickCount64() + milliseconds;
  while (GetTickCount64() < until) {
    MSG message;
    while (PeekMessage(&message, NULL, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessage(&message);
    }
    Sleep(5);
  }
}

// Explicitly bring the window back to a restored, visible state and wait
// until it is no longer iconic. Earlier steps send a real SC_MINIMIZE,
// which DefWindowProc turns into an actual minimize; SW_SHOW does not
// undo that (packaging #108 asserted "visible" with iconic=1, where
// click-through is the correct guard behavior). Only SW_RESTORE (with
// SW_SHOWNORMAL as a fallback) ends a minimize.
static void EnsureWindowRestored(HWND app) {
  ULONGLONG until;
  if (!IsWindowVisible(app)) ShowWindow(app, SW_SHOW);
  if (!IsIconic(app)) return;
  ShowWindow(app, SW_RESTORE);
  until = GetTickCount64() + 5000;
  while (IsIconic(app) && GetTickCount64() < until) Pump(50);
  if (IsIconic(app)) {
    ShowWindow(app, SW_SHOWNORMAL);
    until = GetTickCount64() + 5000;
    while (IsIconic(app) && GetTickCount64() < until) Pump(50);
  }
}

// The test window lives on a private desktop that is never switched to, so
// DWM may report it cloaked briefly after the first ShowWindow, before it
// is composited. That transient cloaked state correctly hit-tests
// transparent (packaging #107 failed exactly this assertion after only a
// 50 ms pump, while later visible checks pumping 350 ms passed). Wait for
// the state to settle instead of asserting mid-transition, and print the
// raw state so any future failure shows which input disagreed.
static void CheckHitTestSettles(HWND app, BOOL expected_transparent,
                                const char* name) {
  ULONGLONG until;
  DWORD cloaked = 0;
  // A "clickable" assertion is only meaningful on a restored window:
  // restore first and wait for iconic=0 before judging hit-testing.
  if (!expected_transparent) EnsureWindowRestored(app);
  until = GetTickCount64() + 2000;
  while (DtvInputGuardHitTestTransparent(&guard) != expected_transparent &&
         GetTickCount64() < until) {
    Pump(50);
  }
  if (!expected_transparent && DtvInputGuardHitTestTransparent(&guard) &&
      !IsIconic(app) && IsWindowVisible(app) &&
      DtvWindowIsCloaked(app)) {
    // Still cloaked only because this desktop is never the input desktop:
    // DWM does not composite it. A minimize/restore cycle is the setup
    // that got the window composited in #107 (restored/shown checks
    // passed); the pure cloaked->transparent invariant is asserted
    // separately above and is not weakened by this test setup.
    printf("note: cycling minimize/restore to composite test window\n");
    ShowWindow(app, SW_MINIMIZE);
    Pump(100);
    // The cycle must end restored (iconic=0), never parked minimized.
    EnsureWindowRestored(app);
    until = GetTickCount64() + 5000;
    while (DtvInputGuardHitTestTransparent(&guard) && GetTickCount64() < until) {
      Pump(50);
    }
    EnsureWindowRestored(app);
  }
  if (FAILED(DwmGetWindowAttribute(app, DWMWA_CLOAKED, &cloaked,
                                   sizeof(cloaked)))) {
    cloaked = 0xffffffffu;
  }
  printf("state: iconic=%d visible=%d cloaked=%lu foreground=%d\n",
         IsIconic(app) != FALSE, IsWindowVisible(app) != FALSE,
         (unsigned long)cloaked, GetForegroundWindow() == app);
  Check(DtvInputGuardHitTestTransparent(&guard) == expected_transparent,
        name);
}

int main(void) {
  // No SwitchDesktop and no input is sent to the user's desktop or apps.
  HDESK original = GetThreadDesktop(GetCurrentThreadId());
  wchar_t name[80];
  HDESK desktop;
  WNDCLASS wc = {0};
  HWND app, child, helper, captured;
  swprintf_s(name, 80, L"DTVInputTest-%lu", GetCurrentProcessId());
  desktop = CreateDesktop(name, NULL, NULL, 0, DESKTOP_CREATEWINDOW |
      DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS, NULL);
  if (!desktop || !SetThreadDesktop(desktop)) return 2;
  wc.lpfnWndProc = WindowProc;
  wc.hInstance = GetModuleHandle(NULL);
  wc.lpszClassName = L"DTVInputGuardTest";
  RegisterClass(&wc);
  app = CreateWindow(wc.lpszClassName, L"DTV test", WS_OVERLAPPEDWINDOW,
      0, 0, 200, 200, NULL, NULL, wc.hInstance, NULL);
  child = CreateWindow(L"STATIC", L"view", WS_CHILD,
      0, 0, 100, 100, app, NULL, wc.hInstance, NULL);
  helper = CreateWindow(L"STATIC", L"unowned helper", WS_POPUP,
      0, 0, 100, 100, NULL, NULL, wc.hInstance, NULL);
  if (!app || !child || !helper) return 3;
  DtvInputGuardStart(&guard, app);
  Check(!DtvInputGuardShouldRelease(FALSE, TRUE, FALSE, FALSE),
      "never release another process's capture");
  Check(!DtvInputGuardShouldRelease(TRUE, FALSE, TRUE, FALSE),
      "preserve drag while a mouse button is held");
  Check(!DtvInputGuardShouldRelease(TRUE, FALSE, FALSE, TRUE),
      "preserve native menu and move/resize loops");
  Check(DtvInputGuardIsMinimizeCommand(WM_SYSCOMMAND, SC_MINIMIZE),
      "minimize command recognized for runner-level handling");
  Check(!DtvInputGuardIsMinimizeCommand(WM_SYSCOMMAND, SC_RESTORE),
      "restore command is not treated as minimize");
  Check(DtvWindowShouldClickThrough(TRUE, TRUE, FALSE),
      "minimized window must click through to the desktop");
  Check(DtvWindowShouldClickThrough(FALSE, FALSE, FALSE),
      "hidden window must click through to the desktop");
  Check(DtvWindowShouldClickThrough(FALSE, TRUE, TRUE),
      "cloaked window (Win+D/virtual desktop) must click through");
  Check(!DtvWindowShouldClickThrough(FALSE, TRUE, FALSE),
      "visible restored window stays clickable");
  Check(DtvWindowShouldRepaint(WM_SIZE, SIZE_RESTORED),
      "restore repaints instead of returning transparent");
  Check(DtvWindowShouldRepaint(WM_SHOWWINDOW, TRUE),
      "tray show repaints instead of returning transparent");
  Check(!DtvWindowShouldRepaint(WM_SIZE, SIZE_MINIMIZED),
      "minimize does not repaint");
  Check(DtvInputGuardShouldRelease(TRUE, TRUE, TRUE, TRUE),
      "deactivation cancels app input even with held buttons");
  SetCapture(helper);
  Check(GetCapture() == helper && GetAncestor(helper, GA_ROOTOWNER) != app,
      "reproduce capture outside main window owner chain");
  captured = GetCapture();
  if (captured && GetAncestor(captured, GA_ROOTOWNER) == app) ReleaseCapture();
  Check(GetCapture() == helper, "previous owner-chain guard misses helper capture");
  SendMessage(app, WM_SIZE, SIZE_MINIMIZED, 0);
  Check(GetCapture() == NULL, "minimize releases helper capture");
  SetCapture(child);
  SendMessage(app, WM_NCACTIVATE, FALSE, 0);
  Check(GetCapture() == NULL, "non-client deactivation releases view capture");
  SetCapture(helper);
  SendMessage(app, WM_SHOWWINDOW, FALSE, 0);
  Check(GetCapture() == NULL, "hide releases unowned helper capture");
  SetCapture(child);
  SendMessage(app, WM_SYSCOMMAND, SC_MINIMIZE, 0);
  Check(GetCapture() == NULL, "release before plugin consumes minimize");
  SetCapture(helper);
  SendMessage(app, WM_ACTIVATEAPP, FALSE, 0);
  Check(GetCapture() == NULL, "switching apps releases capture");
  SetCapture(child);
  SendMessage(app, WM_CANCELMODE, 0, 0);
  Check(GetCapture() == NULL, "cancel mode releases input");
  SetCapture(child);
  Pump(350);
  Check(GetCapture() == NULL, "lost button-up releases without activation event");
  // The SC_MINIMIZE step above really minimized the window via
  // DefWindowProc, and SW_SHOW leaves it iconic (#108: iconic=1 at this
  // assertion). Restore explicitly; CheckHitTestSettles also waits for
  // iconic=0 before asserting.
  ShowWindow(app, SW_RESTORE);
  CheckHitTestSettles(app, FALSE,
      "visible window hit-tests normally while in use");
  ShowWindow(app, SW_MINIMIZE);
  SetCapture(helper);
  Pump(350);
  Check(GetCapture() == NULL, "timer clears stale capture while minimized");
  Check(DtvInputGuardHitTestTransparent(&guard),
      "minimized window rectangle clicks through to the desktop");
  Check((GetWindowLong(app, GWL_EXSTYLE) &
         (WS_EX_TRANSPARENT | WS_EX_LAYERED)) == 0,
      "guard never adds layered click-through styles (recurrence suspect)");
  ShowWindow(app, SW_RESTORE);
  CheckHitTestSettles(app, FALSE, "restored window is clickable again");
  ShowWindow(app, SW_HIDE);
  Pump(350);
  Check(DtvInputGuardHitTestTransparent(&guard),
      "tray-hidden window rectangle clicks through to the desktop");
  ShowWindow(app, SW_SHOW);
  CheckHitTestSettles(app, FALSE, "shown window is clickable again");
  // Leftover styles from a plugin or an older build are stripped once the
  // window is visible again, so it cannot stay blank yet blocking.
  SetWindowLong(app, GWL_EXSTYLE,
      GetWindowLong(app, GWL_EXSTYLE) | WS_EX_TRANSPARENT | WS_EX_LAYERED);
  Pump(350);
  Check((GetWindowLong(app, GWL_EXSTYLE) &
         (WS_EX_TRANSPARENT | WS_EX_LAYERED)) == 0,
      "leftover click-through styles stripped while visible");
  SetCapture(child);
  DtvInputGuardStop(&guard);
  Check(GetCapture() == NULL, "shutdown releases capture and stops timer");
  DestroyWindow(helper);
  DestroyWindow(child);
  DestroyWindow(app);
  UnregisterClass(wc.lpszClassName, wc.hInstance);
  SetThreadDesktop(original);
  CloseDesktop(desktop);
  printf("RESULT: %d passed, %d failed\n", passed, failed);
  return failed ? 1 : 0;
}
