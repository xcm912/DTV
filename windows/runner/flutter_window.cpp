#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() { DtvInputGuardStop(&input_guard_); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  DtvInputGuardStart(&input_guard_, GetHandle());

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    HWND handle = this->GetHandle();
    if (handle != nullptr) {
      ::SetPropW(handle, L"DTV_FIRST_FRAME", reinterpret_cast<HANDLE>(this));
    }
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  DtvInputGuardStop(&input_guard_);
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Minimize and hide can be consumed by plugins. Clean up before delegation.
  if (DtvInputGuardHandleMessage(&input_guard_, message, wparam)) return 0;

  // Jason真机（1.1.38 后仍复现）：打开/最小化后桌面左部约 60% 不能
  // 点击/右键，右侧正常。审计结论：全进程只有一个顶层窗口（本窗口；
  // tray 只挂 Shell_NotifyIcon、screen_retriever 不建窗、webview 未在
  // Windows 注册、media_kit 走纹理），被挡区域的边界就是本窗口矩形——
  // 窗口矩形还在桌面上方拦截点击，但 Flutter 表面没有在画，看起来
  // 不存在。1.1.38 的拦截式强制最小化（SW_FORCEMINIMIZE 后再
  // SetWindowPos(HWND_BOTTOM) 且不走 DefWindowProc）本身就可能把已
  // 最小化窗口的矩形重新摆回桌面上方、又不触发重绘，故撤销拦截：
  // SC_MINIMIZE 交回系统默认处理。真正的防线在输入守卫的不变式：
  // 窗口只要处于最小化/隐藏状态就带点击穿透扩展样式（100 ms 定时器
  // 持续执法），矩形即使被任何路径复活也挡不住桌面；恢复/显示时
  // 立即摘掉穿透并强制重绘（见下），窗口不会以透明矩形回来。
  if (message == WM_ERASEBKGND) {
    // Opaque erase: if the Flutter surface ever comes back blank, the
    // window shows as a solid dark rectangle the user can see and close,
    // never as an invisible click-blocker over the desktop.
    RECT client = GetClientArea();
    HBRUSH brush = ::CreateSolidBrush(RGB(0x12, 0x14, 0x1A));
    ::FillRect(reinterpret_cast<HDC>(wparam), &client, brush);
    ::DeleteObject(brush);
    return 1;
  }

  const bool repaint = DtvWindowShouldRepaint(message, wparam);

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    // A delegated handler may itself change capture or window visibility.
    DtvInputGuardHandleMessage(&input_guard_, message, wparam);
    if (repaint) {
      DtvInputGuardEnforceClickThrough(&input_guard_);
      ::InvalidateRect(hwnd, nullptr, TRUE);
      flutter_controller_->ForceRedraw();
    }
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
