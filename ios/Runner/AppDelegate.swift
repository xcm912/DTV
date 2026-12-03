import Flutter
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let hikerEvaluator = HikerWebEvaluator()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "DTVHikerEvaluator") {
      let channel = FlutterMethodChannel(name: "dtv/hiker", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "evaluate" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let evaluator = self?.hikerEvaluator,
              let args = call.arguments as? [String: String],
              let runner = args["runner"], let source = args["source"],
              runner.utf8.count <= 16 * 1024, source.utf8.count <= 16 * 1024 * 1024 else {
          result(FlutterError(code: "hiker_input", message: "海阔运行参数无效", details: nil))
          return
        }
        evaluator.evaluate(runner: runner, source: source, result: result)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

final class HikerWebEvaluator: NSObject, WKNavigationDelegate {
  private var webView: WKWebView?
  private var reply: FlutterResult?
  private var source = ""
  private var timer: Timer?
  private var starting = false
  private var loadedRunner: String?

  func evaluate(runner: String, source: String, result: @escaping FlutterResult) {
    guard reply == nil else {
      result(FlutterError(code: "hiker_busy", message: "规则运行组件正忙", details: nil))
      return
    }
    self.reply = result
    self.source = source
    timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
      self?.fail("规则运行组件响应超时")
    }
    if let view = webView, loadedRunner == runner {
      run(in: view)
      return
    }
    discardView()
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.navigationDelegate = self
    self.webView = view
    self.loadedRunner = runner
    self.starting = true
    view.loadHTMLString(runner, baseURL: nil)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(starting && (navigationAction.request.url == nil ||
      navigationAction.request.url?.absoluteString == "about:blank")
      ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard starting && webView === self.webView else { return }
    starting = false
    run(in: webView)
  }

  private func run(in webView: WKWebView) {
    Task { @MainActor [weak self, weak webView, source = self.source] in
      guard let webView = webView else { return }
      do {
        let value = try await webView.callAsyncJavaScript(
          "return await globalThis.dtvEvaluate(source);",
          arguments: ["source": source], in: nil, contentWorld: .page
        )
        guard let self = self, webView === self.webView else { return }
        if let text = value as? String, text.utf8.count <= 8 * 1024 * 1024 {
          self.finish(text)
        } else {
          self.fail("规则结果格式无效或过大")
        }
      } catch {
        guard let self = self, webView === self.webView else { return }
        let details = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
        self.fail(details.map { String($0.prefix(500)) } ?? "规则运行失败")
      }
    }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if webView === self.webView { fail("规则进程已退出，请重试或停用该规则") }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    if starting && webView === self.webView { fail("规则运行组件无法加载") }
  }

  private func fail(_ message: String) {
    discardView()
    finish(FlutterError(code: "hiker_evaluation", message: message, details: nil))
  }

  private func discardView() {
    webView?.navigationDelegate = nil
    webView?.stopLoading()
    webView = nil
    loadedRunner = nil
  }

  private func finish(_ value: Any) {
    let result = reply
    reply = nil
    timer?.invalidate()
    timer = nil
    starting = false
    source = ""
    result?(value)
  }
}
