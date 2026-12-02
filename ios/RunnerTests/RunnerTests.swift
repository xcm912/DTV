import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  @MainActor
  func testHikerWorkerEvaluatesWithoutNetworkAccess() throws {
    let app = Bundle(for: AppDelegate.self).bundleURL
    let asset = app.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/hiker_evaluator.html")
    let runner = try String(contentsOf: asset, encoding: .utf8)
    let evaluator = HikerWebEvaluator()
    let callback = expectation(description: "WebKit rule returns")
    evaluator.evaluate(runner: runner, source: """
      JSON.stringify({answer: 6 * 7, network: typeof fetch, subprocess: typeof Worker})
    """) { value in
      XCTAssertEqual(value as? String, #"{"answer":42,"network":"undefined","subprocess":"undefined"}"#)
      callback.fulfill()
    }
    wait(for: [callback], timeout: 8)
  }
}
