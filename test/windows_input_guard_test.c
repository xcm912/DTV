#include "../windows/runner/windows_input_guard.h"
#include <stdio.h>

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
  ShowWindow(app, SW_MINIMIZE);
  SetCapture(helper);
  Pump(350);
  Check(GetCapture() == NULL, "timer clears stale capture while minimized");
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
