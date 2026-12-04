#include "webview_host.h"

#include <wrl.h>

#include <iostream>

#include "util/rohelper.h"

using namespace Microsoft::WRL;

// static
void WebviewHost::Create(
    std::weak_ptr<WebviewPlatform> platform,
    std::optional<std::wstring> user_data_directory,
    std::optional<std::wstring> browser_exe_path,
    std::optional<std::string> arguments, HostCreationCallback callback) {
  wil::com_ptr<CoreWebView2EnvironmentOptions> opts;
  if (arguments.has_value()) {
    opts = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    std::wstring warguments(arguments.value().begin(), arguments.value().end());
    opts->put_AdditionalBrowserArguments(warguments.c_str());
  }

  // WebView2 completes this call on the window thread, which must keep pumping messages.
  const auto hr = CreateCoreWebView2EnvironmentWithOptions(
      browser_exe_path.has_value() ? browser_exe_path->c_str() : nullptr,
      user_data_directory.has_value() ? user_data_directory->c_str() : nullptr, opts.get(),
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [platform, callback](HRESULT result,
                               ICoreWebView2Environment* environment) -> HRESULT {
            const auto live_platform = platform.lock();
            if (live_platform && SUCCEEDED(result) && environment) {
              wil::com_ptr<ICoreWebView2Environment> env(environment);
              auto env3 = env.try_query<ICoreWebView2Environment3>();
              if (env3) {
                callback(std::shared_ptr<WebviewHost>(
                    new WebviewHost(live_platform.get(), std::move(env3))));
                return S_OK;
              }
            }
            callback(nullptr);
            return S_OK;
          })
          .Get());

  if (FAILED(hr)) callback(nullptr);
}

WebviewHost::WebviewHost(WebviewPlatform* platform,
                         wil::com_ptr<ICoreWebView2Environment3> webview_env)
    : webview_env_(webview_env) {
  compositor_ = platform->graphics_context()->CreateCompositor();
}

void WebviewHost::CreateWebview(HWND hwnd, bool offscreen_only,
                                bool owns_window,
                                WebviewCreationCallback callback) {
  CreateWebViewCompositionController(
      hwnd, [hwnd, offscreen_only, owns_window, weak = weak_from_this(),
             callback = std::move(callback)](
                wil::com_ptr<ICoreWebView2CompositionController> controller,
                std::unique_ptr<WebviewCreationError> error) {
        const auto self = weak.lock();
        if (controller && self) {
          std::unique_ptr<Webview> webview(new Webview(
              std::move(controller), self.get(), hwnd, owns_window, offscreen_only));
          callback(std::move(webview), nullptr);
          return;
        }
        if (controller) {
          auto window_controller = controller.try_query<ICoreWebView2Controller>();
          if (window_controller) window_controller->Close();
        }
        if (owns_window) DestroyWindow(hwnd);
        if (self) callback(nullptr, std::move(error));
      });
}

void WebviewHost::CreateWebViewPointerInfo(PointerInfoCreationCallback callback) {

  ICoreWebView2PointerInfo *pointer;
  auto hr = webview_env_->CreateCoreWebView2PointerInfo(&pointer);

  if (FAILED(hr)) {
    callback(nullptr, WebviewCreationError::create(hr, "CreateWebViewPointerInfo failed."));
  } else if (SUCCEEDED(hr)) {
    callback(std::move(wil::com_ptr<ICoreWebView2PointerInfo>(pointer)), nullptr);
  }
}

void WebviewHost::CreateWebViewCompositionController(
    HWND hwnd, CompositionControllerCreationCallback callback) {
  auto hr = webview_env_->CreateCoreWebView2CompositionController(
      hwnd,
      Callback<
          ICoreWebView2CreateCoreWebView2CompositionControllerCompletedHandler>(
          [callback](HRESULT hr,
                     ICoreWebView2CompositionController* compositionController)
              -> HRESULT {
            if (SUCCEEDED(hr)) {
              callback(
                  std::move(wil::com_ptr<ICoreWebView2CompositionController>(
                      compositionController)),
                  nullptr);
            } else {
              callback(nullptr, WebviewCreationError::create(
                                    hr,
                                    "CreateCoreWebView2CompositionController "
                                    "completion handler failed."));
            }

            return S_OK;
          })
          .Get());

  if (FAILED(hr)) {
    callback(nullptr,
             WebviewCreationError::create(
                 hr, "CreateCoreWebView2CompositionController failed."));
  }
}
