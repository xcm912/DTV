import Flutter
import dtv_catpaw_node
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  @MainActor
  func testCatPawImportsAndSearchesWithEmbeddedJitlessNode() async throws {
    let bundledRuntime = try XCTUnwrap(Bundle(for: RunnerTests.self).resourceURL)
      .appendingPathComponent("CatPawRuntime")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = root.appendingPathComponent("runtime", isDirectory: true)
    try FileManager.default.copyItem(at: bundledRuntime, to: runtime)
    let entrypoint = runtime.appendingPathComponent("ios_bootstrap.cjs")
    let id = String(repeating: "a", count: 64)
    let commonJsId = String(repeating: "b", count: 64)
    let commonJs = "module.exports={meta:{name:'CommonJS'},api:async()=>{}};"
    try commonJs.write(to: root.appendingPathComponent(commonJsId + ".js"), atomically: true, encoding: .utf8)
    let source = """
      import http from '../../util/req.js';
      export default {meta:{name:'iOS猫爪验证源'},api:async app=>{
        app.post('/init',async()=>({}));
        app.post('/home',async()=>({class:[{type_id:'1',type_name:'电影'}]}));
        app.post('/homeVod',async()=>({list:[{vod_id:'v1',vod_name:'推荐电影'}]}));
        app.post('/search',async req=>{
          await http.get(app.address().url+req.server.prefix+'/proxy/media.m3u8',{proxy:false});
          return {list:[{vod_id:'v1',vod_name:req.body.wd}]};
        });
        app.post('/detail',async()=>({list:[{vod_id:'v1',vod_play_from:'高清',vod_play_url:'正片$opaque'}]}));
        app.post('/play',async req=>({url:app.address().url+req.server.prefix+'/proxy/media.m3u8'}));
        app.get('/proxy/media.m3u8',async()=> '#EXTM3U');
        app.get('/status',async()=>({wasm:typeof WebAssembly}));
      }};
      """
    try source.write(to: root.appendingPathComponent(id + ".js"), atomically: true, encoding: .utf8)
    let readyFile = root.appendingPathComponent("ready.json")
    let token = UUID().uuidString
    let plugin = DtvCatPawNode()
    let started = expectation(description: "Embedded Node starts")
    var startError: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: ["args": [
      entrypoint.path, root.path, readyFile.path, token,
    ]])) { result in
      startError = result as? FlutterError
      started.fulfill()
    }
    await fulfillment(of: [started], timeout: 5)
    if let startError {
      XCTFail("CatPaw Node could not start (\(startError.code)): \(startError.message ?? "")")
      return
    }
    for _ in 0..<200 {
      if FileManager.default.fileExists(atPath: readyFile.path) { break }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard FileManager.default.fileExists(atPath: readyFile.path) else {
      XCTFail("CatPaw Node did not write ready.json within 20 seconds")
      return
    }
    let ready = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: readyFile)) as? [String: Any])
    if let error = ready["error"] as? String {
      XCTFail("CatPaw Node startup failed: \(error)")
      return
    }
    let origin = try XCTUnwrap(URL(string: try XCTUnwrap(ready["origin"] as? String)))
    func request(_ route: String, _ body: [String: Any]) async throws -> (Int, [String: Any]) {
      var request = URLRequest(url: origin.appendingPathComponent(route))
      request.httpMethod = "POST"
      request.setValue(token, forHTTPHeaderField: "x-dtv-token")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      let (data, response) = try await URLSession.shared.data(for: request)
      return (try XCTUnwrap(response as? HTTPURLResponse).statusCode,
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
    }
    let commonJsValidated = try await request("validate", ["id": commonJsId])
    XCTAssertEqual(commonJsValidated.0, 200)
    let commonJsForgotten = try await request("forget", ["id": commonJsId])
    XCTAssertEqual(commonJsForgotten.0, 200)
    let validated = try await request("validate", ["id": id])
    XCTAssertEqual(validated.0, 200)
    XCTAssertEqual((validated.1["meta"] as? [String: Any])?["name"] as? String, "iOS猫爪验证源")
    let catalog = try await request("call", ["id": id, "operation": "home"])
    XCTAssertEqual((catalog.1["class"] as? [[String: Any]])?.first?["type_name"] as? String, "电影")
    let recommendations = try await request("call", ["id": id, "operation": "homeVod"])
    XCTAssertEqual((recommendations.1["list"] as? [[String: Any]])?.first?["vod_name"] as? String, "推荐电影")
    for query in ["首次搜索", "重复搜索"] {
      let searched = try await request("call", ["id": id, "operation": "search", "body": ["wd": query]])
      XCTAssertEqual(searched.0, 200)
      XCTAssertEqual((searched.1["list"] as? [[String: Any]])?.first?["vod_name"] as? String, query)
    }
    let status = try await request("call", ["id": id, "operation": "status"])
    XCTAssertEqual(status.0, 200)
    XCTAssertEqual(status.1["wasm"] as? String, "undefined")
    let detail = try await request("call", ["id": id, "operation": "detail", "body": ["id": "v1"]])
    XCTAssertEqual(detail.0, 200)
    let play = try await request("call", ["id": id, "operation": "play", "body": ["flag": "高清", "id": "opaque"]])
    XCTAssertEqual(play.0, 200)
    let media = try XCTUnwrap(URL(string: try XCTUnwrap(play.1["url"] as? String)))
    var head = URLRequest(url: media)
    head.httpMethod = "HEAD"
    let (headBody, headResponse) = try await URLSession.shared.data(for: head)
    XCTAssertEqual((headResponse as? HTTPURLResponse)?.statusCode, 200)
    XCTAssertTrue(headBody.isEmpty)
    let (playlist, _) = try await URLSession.shared.data(from: media)
    XCTAssertEqual(String(data: playlist, encoding: .utf8), "#EXTM3U")
    let forgotten = try await request("forget", ["id": id])
    XCTAssertEqual(forgotten.0, 200)
  }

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
