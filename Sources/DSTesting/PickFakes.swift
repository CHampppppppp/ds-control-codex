import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

/// A `PickSourcing` whose answers the test gives: every call is recorded, every completion waits until answered.
final class PickFakeSource: PickSourcing {
    var onRefresh: (PickSnapshot) -> Void = { _ in }
    var onFrontChanged: (ProcessID) -> Void = { _ in }
    var pickable: [ProcessID: Bool] = [:]
    var checked: [ProcessID] = [], watched: [ProcessID?] = [], opened: [ProcessID] = [], closed = 0, refreshes = 0
    var probed: [Int] = []
    var probeAnswer: ((Int) -> PickRect?)?
    /// When set, the probe's reason (`probeResult`); otherwise the reason follows `probe`.
    var probeVerdict: PickProbe?
    var activated: [Int] = [], menus: [Int] = [], leftMenu = 0
    var enteredTexts: [(identity: Int, text: String, mode: PickTextMode)] = []
    var openAnswer: PickSnapshot?
    var refreshAnswer: PickSnapshot?
    var onRefreshCall: (() -> Void)? = nil
    var activateAnswer = PickOutcome(done: .pressed)
    var enterTextAnswer = PickOutcome(done: .focused)
    var menuAnswer: (PickOutcome, PickSnapshot?) = (.init(done: .menu), nil)
    var leaveAnswer: PickSnapshot?
    var position: PickScroll?
    var prepareAnswer = PickPrepareResult.notNeeded
    var prepared: [ProcessID] = []
    /// F32: who the accessibility hit test says a real click reaches (default: no answer, so the window list decides).
    var pointAnswer = PickPointAnswer(hit: .unanswered(reason: "no-element-at-point"), target: nil)
    var pointsAsked: [CGPoint] = []
    func pointOwner(at point: CGPoint, target: ProcessID, _ done: @escaping (PickPointAnswer) -> Void) {
        pointsAsked.append(point)
        done(pointAnswer)
    }

    func prepare(pid: ProcessID, _ done: @escaping (PickPrepareResult) -> Void) { prepared.append(pid); done(prepareAnswer) }
    func checkPickable(_ pid: ProcessID, _ done: @escaping (Bool) -> Void) { checked.append(pid); done(pickable[pid] ?? false) }
    func watchFront(_ pid: ProcessID?) { watched.append(pid) }
    func open(pid: ProcessID, bundle: String?, screens: [CGRect], _ done: @escaping (PickSnapshot?) -> Void) { opened.append(pid); done(openAnswer) }
    func refresh(screens: [CGRect]?, _ done: @escaping (PickSnapshot?) -> Void) { refreshes += 1; onRefreshCall?(); done(refreshAnswer) }
    func probeResult(_ identity: Int, _ done: @escaping (PickProbe) -> Void) {
        if let probeVerdict { probed.append(identity); done(probeVerdict); return }
        probe(identity) { done($0.map(PickProbe.live) ?? .unknownIdentity) }
    }
    func probe(_ identity: Int, _ done: @escaping (PickRect?) -> Void) {
        probed.append(identity)
        if let probeAnswer {
            done(probeAnswer(identity))
            return
        }
        guard let snap = refreshAnswer ?? openAnswer,
              let idx = snap.identities.firstIndex(of: identity),
              idx < snap.elements.count else {
            done(nil)
            return
        }
        done(snap.elements[idx].rect)
    }
    func close() { closed += 1 }
    /// Holds each activation's answer (the perform is under way) until the test releases `heldActivations`.
    var holdActivate = false
    var heldActivations: [() -> Void] = []
    func activate(_ identity: Int, _ done: @escaping (PickOutcome) -> Void) {
        activated.append(identity)
        let answer = activateAnswer
        if holdActivate { heldActivations.append { done(answer) } } else { done(answer) }
    }
    func enterText(_ proof: Announced, _ text: String, mode: PickTextMode, identity: Int, _ done: @escaping (PickOutcome) -> Void) {
        enteredTexts.append((identity, text, mode))
        done(enterTextAnswer)
    }
    func showMenu(_ identity: Int, _ done: @escaping (PickOutcome, PickSnapshot?) -> Void) { menus.append(identity); done(menuAnswer.0, menuAnswer.1) }
    func leaveMenu(_ done: @escaping (PickSnapshot?) -> Void) { leftMenu += 1; done(leaveAnswer) }
    func scrollPosition(_ identity: Int, _ done: @escaping (PickScroll?) -> Void) { done(position) }
}

/// Counts what the overlay asks the screen to do.
final class PickFakeCanvas: PickCanvas {
    var layouts: [[CGRect]] = [], toggles: [(Int, Bool)] = [], rings: [CGRect?] = [], bars: [PickBar?] = []
    var bubbles: [PickBubble?] = [], banners: [PickBanner?] = [], visible: [Bool] = []
    func setDots(_ rects: [CGRect], hidden: Int?, color: PickColor) { layouts.append(rects) }
    func setDot(_ index: Int, hidden: Bool) { toggles.append((index, hidden)) }
    func placeRing(_ rect: CGRect?, color: PickColor) { rings.append(rect) }
    func setBar(_ bar: PickBar?) { bars.append(bar) }
    func setBubble(_ bubble: PickBubble?, color: PickColor) { bubbles.append(bubble) }
    func setBanner(_ banner: PickBanner?) { banners.append(banner) }
    func setVisible(_ visible: Bool) { self.visible.append(visible) }
    func setPulse(_ active: Bool, color: PickColor) {}
    func settled(_ done: @escaping (Bool) -> Void) { done(seen) }
    /// What the screen answers when asked whether it shows it.
    var seen = true
    var candidates: [[CGRect]] = [], arrows: [PickArrow?] = []
    func setCandidates(_ rects: [CGRect], color: PickColor) { candidates.append(rects) }
    func setArrow(_ arrow: PickArrow?, color: PickColor) { arrows.append(arrow) }
}

func pickSnapshot(_ rects: [CGRect], identities: [Int]? = nil, window: CGRect = CGRect(x: 0, y: 0, width: 1000, height: 800),
                  menu: Bool = false, labels: [String]? = nil, generation: Int = 1) -> PickSnapshot {
    let elements = rects.enumerated().map { i, r in
        PickElement(id: "\(generation):\(i)", kind: .button, label: labels?[i] ?? "item \(i)", rect: PickRect(r), actions: [.press])
    }
    return PickSnapshot(pid: 42, bundle: "com.example.app", generation: generation, window: window, elements: elements,
                        identities: identities ?? rects.indices.map { $0 + 1 }, stats: .init(), menu: menu)
}
