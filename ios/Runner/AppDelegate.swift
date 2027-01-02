import Flutter
import dtv_catpaw_node
import UIKit
import WebKit
import AVKit
import AVFoundation
import MediaPlayer

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let hikerEvaluator = HikerWebEvaluator()
  private let iduanjuDevice = IduanJuDevice()
  private var volumeView: MPVolumeView?
  private var volumeBeforeMute: Float = 0.5

  private func systemVolumeState() -> [String: Any] {
    let volume = AVAudioSession.sharedInstance().outputVolume
    return ["volume": Double(volume), "muted": volume == 0]
  }

  private func volumeSlider() -> UISlider? {
    if volumeView == nil {
      try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
      try? AVAudioSession.sharedInstance().setActive(true)
      let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
      // In the hierarchy but near-invisible: hidden/alpha 0
      // breaks the slider write. Its presence suppresses the
      // system volume HUD; Dart shows its own hint instead.
      view.alpha = 0.01
      view.isUserInteractionEnabled = false
      window?.rootViewController?.view.insertSubview(view, at: 0)
      volumeView = view
    }
    return volumeView?.subviews.compactMap { $0 as? UISlider }.first
  }

  private func handleSystemVolume(_ call: FlutterMethodCall) -> Any? {
    switch call.method {
    case "ensureSpeaker":
      // Bili音乐息屏/操作其他内容后声音消失或进听筒
      // (Jason 1.1.87): re-assert playback category and, if
      // the route fell back to the receiver, override to the
      // loudspeaker. Headphones/Bluetooth routes untouched.
      let session = AVAudioSession.sharedInstance()
      try? session.setCategory(.playback, mode: .default)
      try? session.setActive(true)
      if session.currentRoute.outputs.contains(where: {
        $0.portType == .builtInReceiver
      }) {
        try? session.overrideOutputAudioPort(.speaker)
      }
      return nil
    case "getVolume":
      return systemVolumeState()
    case "setVolume":
      let args = call.arguments as? [String: Any] ?? [:]
      let fraction = Float(min(1, max(0, args["volume"] as? Double ?? 0)))
      volumeSlider()?.setValue(fraction, animated: false)
      if fraction > 0 { volumeBeforeMute = fraction }
      return systemVolumeState()
    case "adjustVolume":
      let args = call.arguments as? [String: Any] ?? [:]
      let direction = args["direction"] as? Int ?? 0
      let current = AVAudioSession.sharedInstance().outputVolume
      if direction == 0 {
        // No system mute API: remember and restore.
        if current > 0 {
          volumeBeforeMute = current
          volumeSlider()?.setValue(0, animated: false)
        } else {
          volumeSlider()?.setValue(volumeBeforeMute, animated: false)
        }
      } else {
        let next = min(1, max(0, current + Float(direction) * 0.0625))
        volumeSlider()?.setValue(next, animated: false)
        if next > 0 { volumeBeforeMute = next }
      }
      return systemVolumeState()
    default:
      return FlutterMethodNotImplemented
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "DTVCatPawNode") {
      DtvCatPawNode.register(with: registrar)
    }
    if let registrar = registrar(forPlugin: "DTVIduanJuCookies") {
      let channel = FlutterMethodChannel(name: "dtv/iduanju_cookies", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        let args = call.arguments as? [String: Any] ?? [:]
        let domains = args["domains"] as? [String] ?? []
        func allowed(_ value: String) -> Bool {
          let host = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
          return domains.contains { raw in
            let domain = raw.lowercased()
            let base = domain.hasPrefix("*.") ? String(domain.dropFirst(2)) : domain
            return host == base || base.hasSuffix("." + host)
              || (domain.hasPrefix("*.") && host.hasSuffix("." + base))
          }
        }
        guard call.method == "cookies" || call.method == "clearCookies" else {
          result(FlutterMethodNotImplemented); return
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { all in
          let cookies = all.filter { allowed($0.domain) }
          if call.method == "clearCookies" {
            let group = DispatchGroup()
            for cookie in cookies { group.enter(); store.delete(cookie) { group.leave() } }
            group.notify(queue: .main) { result(nil) }
          } else {
            result(cookies.map { cookie -> [String: Any] in
              ["name": cookie.name, "value": cookie.value, "domain": cookie.domain,
               "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly,
               "hostOnly": !cookie.domain.hasPrefix("."),
               "expires": cookie.expiresDate?.timeIntervalSince1970 ?? -1]
            })
          }
        }
      }
    }
    if let registrar = registrar(forPlugin: "DTVIduanJuDevice") {
      let channel = FlutterMethodChannel(name: "dtv/iduanju_device", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(FlutterMethodNotImplemented); return }
        let plugin = self.valuePublished(byPlugin: "FVPVideoPlayerPlugin") as? NSObject
        self.iduanjuDevice.handle(call, result: result, plugin: plugin,
          view: self.window?.rootViewController?.view)
      }
    }
    if let registrar = registrar(forPlugin: "DTVSystemVolume") {
      // System volume is the single volume on iOS/iPadOS
      // (Jason 1.1.61 移动端音量同步): player gain pinned to
      // 1.0 in Dart, slider/gesture/mute write the system
      // volume through a near-invisible MPVolumeView (the only
      // public write path), hardware keys/control centre read
      // back via AVAudioSession.outputVolume.
      let channel = FlutterMethodChannel(name: "dtv/system_volume", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(FlutterMethodNotImplemented); return }
        result(self.handleSystemVolume(call))
      }
    }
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

final class IduanJuDevice: NSObject, AVPictureInPictureControllerDelegate, AVPlayerItemLegibleOutputPushDelegate {
  private let synthesizer = AVSpeechSynthesizer()
  private var pip: AVPictureInPictureController?
  private var layer: AVPlayerLayer?
  private var availability: NSKeyValueObservation?
  private var pending = false
  private weak var captionItem: AVPlayerItem?
  private var captionOutput: AVPlayerItemLegibleOutput?
  private var caption = ""

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, plugin: NSObject?, view: UIView?) {
    if call.method == "stopSpeech" {
      synthesizer.stopSpeaking(at: .immediate)
      result(nil)
      return
    }
    if call.method == "speak", let text = call.arguments as? String, !text.isEmpty {
      try? AVAudioSession.sharedInstance().setCategory(.playback)
      synthesizer.stopSpeaking(at: .immediate)
      let utterance = AVSpeechUtterance(string: String(text.prefix(24000)))
      utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? "zh-CN")
      synthesizer.speak(utterance)
      result(nil)
      return
    }
    if call.method == "inPictureInPicture" {
      result(pending || pip?.isPictureInPictureActive == true)
      return
    }
    if call.method == "stopPictureInPicture" {
      if let pip = pip, pip.isPictureInPictureActive {
        pip.stopPictureInPicture()
      } else {
        clear()
      }
      result(nil)
      return
    }

    let args = call.arguments as? [String: Any] ?? [:]
    guard let id = args["player"] as? NSNumber, let player = player(id, in: plugin) else {
      result(call.method == "tracks" ? [] as [[String: Any]] : nil)
      return
    }
    switch call.method {
    case "configurePlayback":
      // AVFoundation chooses the device's hardware decoder and adaptive HLS
      // variant. Allow enough forward buffering for high bitrate VOD.
      player.automaticallyWaitsToMinimizeStalling = true
      player.currentItem?.preferredForwardBufferDuration = 30
      result(nil)
    case "subtitle":
      result(player.currentItem === captionItem ? caption : "")
    case "pictureInPicture":
      guard AVPictureInPictureController.isPictureInPictureSupported(), let view = view else {
        result(false)
        return
      }
      result(start(player, in: view))
    case "tracks", "selectTrack":
      let kind = args["kind"] as? String == "audio" ? AVMediaCharacteristic.audible : .legible
      guard let item = player.currentItem else {
        result(call.method == "tracks" ? [] as [[String: Any]] : nil)
        return
      }
      item.asset.loadMediaSelectionGroup(for: kind) { group, _ in
        DispatchQueue.main.async {
          guard let group = group else {
            result(call.method == "tracks" ? [] as [[String: Any]] : nil)
            return
          }
          if call.method == "selectTrack" {
            let index = Int(args["id"] as? String ?? "") ?? -1
            if group.options.indices.contains(index) {
              if kind == .legible { self.observeCaptions(in: item) }
              item.select(group.options[index], in: group)
            } else if kind == .legible {
              item.select(nil, in: group)
              self.clearCaptions()
            } else {
              item.selectMediaOptionAutomatically(in: group)
            }
            result(nil)
          } else {
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            let options = group.options.enumerated().map { index, option -> [String: Any] in
              ["id": String(index), "label": option.displayName, "selected": option == selected]
            }
            result(options)
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func observeCaptions(in item: AVPlayerItem) {
    clearCaptions()
    let output = AVPlayerItemLegibleOutput()
    output.suppressesPlayerRendering = true
    output.setDelegate(self, queue: .main)
    item.add(output)
    captionItem = item
    captionOutput = output
  }

  private func clearCaptions() {
    if let output = captionOutput { captionItem?.remove(output) }
    captionOutput = nil
    captionItem = nil
    caption = ""
  }

  func legibleOutput(_ output: AVPlayerItemLegibleOutput,
    didOutputAttributedStrings strings: [NSAttributedString],
    nativeSampleBuffers: [Any], forItemTime itemTime: CMTime) {
    guard output === captionOutput else { return }
    caption = strings.map(\.string).joined(separator: "\n")
  }

  func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
    if output === captionOutput { caption = "" }
  }

  private func player(_ id: NSNumber, in plugin: NSObject?) -> AVPlayer? {
    // The pinned video_player_avfoundation version publishes its registrar instance.
    let lookup = NSSelectorFromString("playersByIdentifier")
    let getter = NSSelectorFromString("player")
    guard let plugin = plugin, plugin.responds(to: lookup),
          let players = plugin.perform(lookup)?.takeUnretainedValue() as? NSDictionary,
          let entry = players[id] as? NSObject, entry.responds(to: getter) else { return nil }
    return entry.perform(getter)?.takeUnretainedValue() as? AVPlayer
  }

  private func start(_ player: AVPlayer, in view: UIView) -> Bool {
    if pending || pip?.isPictureInPictureActive == true { return true }
    try? AVAudioSession.sharedInstance().setCategory(.playback)
    try? AVAudioSession.sharedInstance().setActive(true)
    let layer = AVPlayerLayer(player: player)
    // Attach a small layer behind the Flutter presentation while PiP uses it.
    layer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
    view.layer.insertSublayer(layer, at: 0)
    guard let controller = AVPictureInPictureController(playerLayer: layer) else {
      layer.removeFromSuperlayer()
      return false
    }
    self.layer = layer
    pip = controller
    pending = true
    controller.delegate = self
    availability = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) {
      [weak self, weak controller] value, _ in
      DispatchQueue.main.async {
        guard let self = self, let controller = controller,
              self.pip === controller, self.pending, value.isPictureInPicturePossible else { return }
        self.availability?.invalidate()
        controller.startPictureInPicture()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak controller] in
      guard let self = self, let controller = controller, self.pip === controller,
            self.pending, !controller.isPictureInPictureActive else { return }
      self.clear()
    }
    return true
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    pending = false
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
    clear()
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error) {
    clear()
  }

  private func clear() {
    pending = false
    availability = nil
    pip = nil
    layer?.removeFromSuperlayer()
    layer = nil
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
    if let view = webView, loadedRunner == runner {
      run(in: view)
      return
    }
    discardView()
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    if #available(iOS 17.0, *) {
      // This WebView evaluates rules while detached from the UI.
      configuration.preferences.inactiveSchedulingPolicy = .none
    }
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.navigationDelegate = self
    self.webView = view
    self.loadedRunner = runner
    self.starting = true
    setDeadline(11, message: "规则运行组件加载超时")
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
    setDeadline(10, message: "规则进程未返回结果")
    Task { @MainActor [weak self, weak webView, source = self.source] in
      guard let webView = webView else { return }
      do {
        let value = try await webView.callAsyncJavaScript(
          "return await globalThis.dtvEvaluate(source, 7000);",
          arguments: ["source": source], in: nil, contentWorld: .page
        )
        guard let self = self, webView === self.webView else { return }
        guard let text = value as? String, text.utf8.count <= 8 * 1024 * 1024 else {
          self.fail("规则结果格式无效或过大")
          return
        }
        self.finish(text)
      } catch {
        guard let self = self, webView === self.webView else { return }
        let details = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
        self.fail(String((details ?? error.localizedDescription).prefix(500)))
      }
    }
  }

  private func setDeadline(_ seconds: TimeInterval, message: String) {
    timer?.invalidate()
    let deadline = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
      self?.fail(message)
    }
    timer = deadline
    RunLoop.main.add(deadline, forMode: .common)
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
