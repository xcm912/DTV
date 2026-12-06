import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  @MainActor
  func testHikerWorkerEvaluatesWithoutNetworkAccess() async throws {
    let app = Bundle(for: AppDelegate.self).bundleURL
    let asset = app.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/hiker_evaluator.html")
    let runner = try String(contentsOf: asset, encoding: .utf8)
    let evaluator = HikerWebEvaluator()
    for phase in ["cold", "reused"] {
      let callback = expectation(description: "WebKit rule returns (\(phase))")
      evaluator.evaluate(runner: runner, source: """
        JSON.stringify({answer: 6 * 7, network: typeof fetch, subprocess: typeof Worker})
      """) { value in
        defer { callback.fulfill() }
        if let error = value as? FlutterError {
          XCTFail("WebKit rule failed (\(phase)): \(error.code) \(error.message ?? "")")
          return
        }
        XCTAssertEqual(value as? String, #"{"answer":42,"network":"undefined","subprocess":"undefined"}"#)
      }
      await fulfillment(of: [callback], timeout: 25)
    }
  }
}
