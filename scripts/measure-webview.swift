// TASTE-106 / 308: measure pages in a real WKWebView (the engine of the app's window), not in Chrome.
//
//   swift scripts/measure-webview.swift plan.json > results.jsonl
//
// plan.json: { "width": 1204, "height": 1024, "idleSeconds": 10, "cases": [
//   { "label": "…", "url": "file:///…" | "http://localhost:…", "setup": "<js run after load>",
//     "act": "<async js body: what one round of motion does; awaited>", "rounds": 8, "gap": 700 } ] }
//
// For each case: load, run `setup`, settle 2 s, then
//   - idle: CPU of the WebKit processes this script started (WebContent + GPU + Networking) and of this process, over
//     `idleSeconds`, plus how many animation frames the page itself asked for in that time;
//   - motion: `rounds` × (`act`, wait `gap` ms) with a requestAnimationFrame probe running, CPU over that time, and the
//     frame intervals (fps, p95, worst, frames over 1.5 × the display's frame).
// One JSON line per case on stdout. The window is on screen: WebKit throttles hidden or occluded windows.
import AppKit
import WebKit

struct Case: Decodable { let label: String; let url: String; let setup: String?; let act: String?; let rounds: Int?; let gap: Int? }
struct Plan: Decodable { let width: Double?; let height: Double?; let idleSeconds: Double?; let cases: [Case] }

let plan = try! JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))

/// CPU seconds of each pid, from `ps` (resolution 0.01 s).
func cpuSeconds(_ pids: [Int32]) -> Double {
  guard !pids.isEmpty else { return 0 }
  let ps = Process(); ps.executableURL = URL(fileURLWithPath: "/bin/ps")
  ps.arguments = ["-o", "time=", "-p", pids.map(String.init).joined(separator: ",")]
  let pipe = Pipe(); ps.standardOutput = pipe; try! ps.run()
  // Read before waiting: a full process list overflows the pipe and ps would block on it forever.
  let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  ps.waitUntilExit()
  return text.split(separator: "\n").reduce(0) { sum, line in
    // [[dd-]hh:]mm:ss.cc
    let parts = line.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0.replacingOccurrences(of: "-", with: ":").split(separator: ":").last!) ?? 0 }
    return sum + parts.reversed().enumerated().reduce(0) { $0 + $1.element * pow(60, Double($1.offset)) }
  }
}

/// WebKit helper processes (WebContent, GPU, Networking) running now.
func webkitPids() -> Set<Int32> {
  let ps = Process(); ps.executableURL = URL(fileURLWithPath: "/bin/ps"); ps.arguments = ["-axo", "pid=,comm="]
  let pipe = Pipe(); ps.standardOutput = pipe; try! ps.run()
  // Read before waiting: a full process list overflows the pipe and ps would block on it forever.
  let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  ps.waitUntilExit()
  return Set(text.split(separator: "\n").compactMap { line -> Int32? in
    let fields = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
    guard fields.count == 2, fields[1].contains("com.apple.WebKit.") else { return nil }
    return Int32(fields[0])
  })
}

let probe = """
window.__probe = { frames: [], asked: 0, run: false };
const raf = window.requestAnimationFrame.bind(window);
window.requestAnimationFrame = f => { window.__probe.asked++; return raf(f) };
window.__probeStart = () => { const p = window.__probe; p.frames = []; p.run = true; let last = performance.now();
  const loop = t => { p.frames.push(t - last); last = t; if (p.run) raf(loop) }; raf(loop) };
window.__probeStop = () => { const p = window.__probe; p.run = false; const f = p.frames.slice(2).sort((a, b) => a - b);
  if (!f.length) return { n: 0 }; const avg = f.reduce((a, b) => a + b, 0) / f.length, base = f[Math.floor(f.length * 0.1)];
  return { n: f.length, fps: 1000 / avg, p95: f[Math.floor(f.length * 0.95)], worst: f[f.length - 1], vsync: base, over: f.filter(x => x > base * 1.5).length } };
"""

final class Runner: NSObject, WKNavigationDelegate {
  let window: NSWindow, view: WKWebView
  var index = 0, before: Set<Int32> = []
  var loaded: (() -> Void)?
  override init() {
    let size = NSSize(width: plan.width ?? 1204, height: plan.height ?? 1024)
    window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size), styleMask: [.titled], backing: .buffered, defer: false)
    let config = WKWebViewConfiguration()
    config.userContentController.addUserScript(WKUserScript(source: probe, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
    view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
    super.init()
    view.navigationDelegate = self
    window.contentView = view
    window.title = "measure-webview"
    window.makeKeyAndOrderFront(nil)
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?(); loaded = nil }
  func js(_ source: String) async -> Any? { try? await view.callAsyncJavaScript(source, arguments: [:], contentWorld: .page) }
  func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

  func run() async {
    before = webkitPids()
    for item in plan.cases {
      FileHandle.standardError.write("measuring \(item.label)\n".data(using: .utf8)!)
      await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        loaded = { done.resume() }
        // A page that never finishes loading still gets measured after 20 s, instead of hanging the run.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.loaded?(); self?.loaded = nil }
        let url = URL(string: item.url)!
        if url.isFileURL { view.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/")) } else { view.load(URLRequest(url: url)) }
      }
      if let setup = item.setup { _ = await js(setup) }
      await pause(2)
      let pids = Array(webkitPids().subtracting(before)) + [getpid()]
      // idle
      _ = await js("window.__probe.asked = 0")
      let idle = plan.idleSeconds ?? 10
      var cpu0 = cpuSeconds(pids); var t0 = Date()
      await pause(idle)
      let idleCpu = (cpuSeconds(pids) - cpu0) / Date().timeIntervalSince(t0) * 100
      let asked = await js("return window.__probe.asked") as? Int ?? -1
      // motion
      var motion: Any = NSNull(), moveCpu = 0.0
      if let act = item.act {
        _ = await js("window.__probeStart()")
        cpu0 = cpuSeconds(pids); t0 = Date()
        for _ in 0..<(item.rounds ?? 8) { _ = await js(act); await pause(Double(item.gap ?? 700) / 1000) }
        moveCpu = (cpuSeconds(pids) - cpu0) / Date().timeIntervalSince(t0) * 100
        motion = await js("return window.__probeStop()") ?? NSNull()
      }
      let line: [String: Any] = ["label": item.label, "idleCpu": (idleCpu * 10).rounded() / 10, "idleFramesAsked": asked,
                                 "moveCpu": (moveCpu * 10).rounded() / 10, "motion": motion, "processes": pids.count]
      print(String(data: try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]), encoding: .utf8)!)
      fflush(stdout)
      index += 1
    }
    NSApp.terminate(nil)
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let runner = Runner()
app.activate(ignoringOtherApps: true)
Task { @MainActor in await runner.run() }
app.run()
