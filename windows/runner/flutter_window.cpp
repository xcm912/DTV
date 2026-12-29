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

  // Jason真机（1.1.38 后仍复现，1.1.47 使用几分钟后又复现）：桌面左部
  // 约 2/3 不能点击/右键，右侧正常。审计结论：全进程只有一个顶层窗口
  // （本窗口；tray 只挂 Shell_NotifyIcon、screen_retriever 不建窗、
  // webview 未在 Windows 注册、media_kit 走纹理），被挡区域的边界就是
  // 本窗口矩形——矩形还在桌面上方拦截点击，但 Flutter 表面没有在画。
  // 1.1.42 的不变式（最小化/隐藏时给窗口加 WS_EX_TRANSPARENT|
  // WS_EX_LAYERED 并 SetWindowPos 刷新框架、100 ms 定时器执法）真机
  // 仍复现，且它本身可疑：对已最小化窗口 SetWindowPos 可能把矩形
  // 摆回桌面上方，反复切换 WS_EX_LAYERED 又可能让 Flutter 合成表面
  // 空白；判定还漏了 cloaked 状态（Win+D/虚拟桌面时 IsWindowVisible
  // 为真、IsIconic 为假，旧不变式认为窗口可点）。故撤销样式切换，
  // 改不变式为命中测试：窗口只要最小化/隐藏/cloaked，WM_NCHITTEST
  // 一律返回 HTTRANSPARENT，点击直达桌面——每次点击现查状态，不依赖
  // 定时器、不改扩展样式、不碰已最小化窗口的框架。恢复/显示时摘掉
  // 残留穿透样式并强制整窗重绘，窗口不会以透明矩形回来。
  if (message == WM_NCHITTEST &&
      DtvInputGuardHitTestTransparent(&input_guard_)) {
    return HTTRANSPARENT;
  }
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
      DtvInputGuardStripClickThroughStyles(&input_guard_);
      ::RedrawWindow(hwnd, nullptr, nullptr,
                     RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN |
                         RDW_UPDATENOW);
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
