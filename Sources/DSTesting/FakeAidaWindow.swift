import DSApp
import DSAudio
import DSConfig
import DSRuntime
import Foundation

/// AIDA's chat without a window: what its page is told is kept.
final class FakeAidaWindow: AidaSurface {
    var shown = false, folds: [Bool] = [], state: [String: Any] = [:], lights: [String] = []
    func show() { shown = true }
    func hide() -> Double? { shown = false; return 0.05 }
    var at = CGPoint.zero, places: [CGPoint] = []
    func move(x: Double, y: Double) -> Bool { at.x = min(100, at.x + x); at.y += y; return at.x >= 100 }
    func placed() { places.append(at) }
    func fold(_ folded: Bool) { folds.append(folded) }
    var keyboard = true, pad: [String] = []
    func call(_ function: String, _ argument: Any?) { if function.contains("__dsControl"), let sent = argument as? [String: Any] { pad.append(sent["type"] as? String ?? ""); return }; if let light = argument as? String { lights.append(light) }; if let argument = argument as? [String: Any] { state = argument } }
    var lines: [[String: Any]] { state["lines"] as? [[String: Any]] ?? [] }
    var doing: String { state["doing"] as? String ?? "" }
}
