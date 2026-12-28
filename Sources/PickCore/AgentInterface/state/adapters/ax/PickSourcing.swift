// PICK-PAD (design §2.3): the interface tree of the app in front, as the picking layers see it.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// The AX side, as `PickControl` sees it. Completions come on the AX thread.
package protocol PickSourcing: AnyObject {
    var onRefresh: (PickSnapshot) -> Void { get set }
    var onFrontChanged: (ProcessID) -> Void { get set }
    func checkPickable(_ pid: ProcessID, _ done: @escaping (Bool) -> Void)
    func watchFront(_ pid: ProcessID?)
    func open(pid: ProcessID, bundle: String?, screens: [CGRect], _ done: @escaping (PickSnapshot?) -> Void)
    func refresh(screens: [CGRect]?, _ done: @escaping (PickSnapshot?) -> Void)
    func close()
    func activate(_ identity: Int, _ done: @escaping (PickOutcome) -> Void)
    /// The Agent's actions: each takes the announcement's proof, so an unannounced Agent action does not compile.
    func performAction(_ proof: Announced, _ action: PickElement.Action, identity: Int, _ done: @escaping (PickOutcome) -> Void)
    func enterText(_ proof: Announced, _ text: String, mode: PickTextMode, identity: Int, _ done: @escaping (PickOutcome) -> Void)
    func showMenu(_ identity: Int, _ done: @escaping (PickOutcome, PickSnapshot?) -> Void)
    func leaveMenu(_ done: @escaping (PickSnapshot?) -> Void)
    func scrollPosition(_ identity: Int, _ done: @escaping (PickScroll?) -> Void)
    func probe(_ identity: Int, _ done: @escaping (PickRect?) -> Void)
    /// The probe with its reason: why an element can no longer be used, or that a fuller read is needed.
    func probeResult(_ identity: Int, _ done: @escaping (PickProbe) -> Void)
    func readText(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int)?) -> Void)
    /// Switches a web-engine app's accessibility tree on, once, when it is bound as the target (`pick target`).
    func prepare(pid: ProcessID, _ done: @escaping (PickPrepareResult) -> Void)
    func readTextWithScroll(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int, Double?)?) -> Void)
    /// F32: who a real click at `point` reaches (the system-wide accessibility hit test), and the target as named.
    func pointOwner(at point: CGPoint, target: ProcessID, _ done: @escaping (PickPointAnswer) -> Void)
    var isMutating: Bool { get }
}

extension PickSourcing {
    package var isMutating: Bool { false }
    package func pointOwner(at point: CGPoint, target: ProcessID, _ done: @escaping (PickPointAnswer) -> Void) {
        done(PickPointAnswer(hit: .unanswered(reason: "no-accessibility-source"), target: nil))
    }
    package func prepare(pid: ProcessID, _ done: @escaping (PickPrepareResult) -> Void) {
        done(.notNeeded)
    }
    package func probe(_ identity: Int, _ done: @escaping (PickRect?) -> Void) {
        done(nil)
    }
    package func probeResult(_ identity: Int, _ done: @escaping (PickProbe) -> Void) {
        probe(identity) { done($0.map(PickProbe.live) ?? .unknownIdentity) }
    }
    package func readText(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int)?) -> Void) {
        done(nil)
    }
    package func readTextWithScroll(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int, Double?)?) -> Void) {
        readText(pid: pid, screens: screens) { res in
            done(res.map { ($0.0, $0.1, nil) })
        }
    }
    package func performAction(_ proof: Announced, _ action: PickElement.Action, identity: Int, _ done: @escaping (PickOutcome) -> Void) {
        switch action {
        case .menu: showMenu(identity) { outcome, _ in done(outcome) }
        default: activate(identity, done)
        }
    }
    package func enterText(_ proof: Announced, _ text: String, mode: PickTextMode, identity: Int, _ done: @escaping (PickOutcome) -> Void) {
        done(.init(done: .none))
    }
}

extension AXSource: PickSourcing {}
