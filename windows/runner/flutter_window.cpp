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

  // Jason真机：最小化后屏幕左 2/3（窗口原矩形）不能右键/点其他
  // 应用。透明合成的无标题栏窗口若最小化消息被插件委托层消费、
  // 没落到 DefWindowProc，窗口视觉消失但矩形仍拦截桌面点击。
  // 在 runner 层确定性最小化：强制 iconic 并沉底，不依赖委托链。
  if (DtvInputGuardIsMinimizeCommand(message, wparam)) {
    ::ShowWindow(hwnd, SW_FORCEMINIMIZE);
    if (!::IsIconic(hwnd)) {
      ::ShowWindow(hwnd, SW_MINIMIZE);
    }
    ::SetWindowPos(hwnd, HWND_BOTTOM, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    return 0;
  }
  if (message == WM_SIZE && wparam == SIZE_MINIMIZED &&
      !::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_FORCEMINIMIZE);
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    // A delegated handler may itself change capture or window visibility.
    DtvInputGuardHandleMessage(&input_guard_, message, wparam);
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
