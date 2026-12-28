import Foundation
import PAL
import XCTest
@testable import PickCore

/// XP-113: the pure decisions of the pick adapter, on every system. The macOS tests that also reach the system calls
/// (Tests/ds-padTests/AXAdapterTests, PickCoverTests) stay where they were.
final class PickDecisionTests: XCTestCase {
    func testTheHitDecision() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 20)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 1, hitAncestors: [], targetAncestors: [], hitFrame: nil, targetRect: rect), .target)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 5, hitAncestors: [4, 1], targetAncestors: [], hitFrame: nil, targetRect: rect), .inside)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 9, hitAncestors: [], targetAncestors: [9],
                                            hitFrame: CGRect(x: 0, y: 0, width: 102, height: 21), targetRect: rect), .sameStopWrapper)
        XCTAssertEqual(AXHitDecision.decide(target: 1, hit: 9, hitAncestors: [], targetAncestors: [9],
                                            hitFrame: CGRect(x: 0, y: 0, width: 800, height: 600), targetRect: rect), .other)
    }

    /// A neutral role and a macOS one read the same to the Agent.
    func testWhatIsOnTopReadsTheSameFromEitherVocabulary() {
        XCTAssertEqual(AXHitDecision.describe(role: UIRole.button.rawValue, name: nil), "Button")
        XCTAssertEqual(AXHitDecision.describe(role: "AXButton", name: nil), "Button")
        XCTAssertEqual(AXHitDecision.describe(role: UIRole.link.rawValue, name: " Next\u{200B} page "), "Link \"Next page\"")
        XCTAssertEqual(AXHitDecision.describe(role: nil, name: nil), "Unknown")
    }

    func testWhoAnswersAPoint() {
        let target = PickPointApp(pid: 88, name: "Browser", bundle: "b", bundlePath: "/Apps/Browser.app")
        let helper = PickPointApp(pid: 91, name: "Browser Helper", bundlePath: "/Apps/Browser.app/Contents/Helper.app")
        let window: () -> (pid: ProcessID, name: String?)? = { (501, "Notes") }
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(helper), target: target), targetPid: 88, ownPid: 999, window: window),
                       .clear(fallback: nil))
        let dock = PickPointApp(pid: 70, name: "Dock", bundle: PickCover.dockBundle)
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .app(dock), target: target), targetPid: 88, ownPid: 999, window: window),
                       .covered(by: "Dock", dock: true))
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .unanswered(reason: "no-pid"), target: target), targetPid: 88, ownPid: 999,
                                        window: window), .covered(by: "Notes", dock: false))
        XCTAssertEqual(PickCover.decide(PickPointAnswer(hit: .unanswered(reason: "no-pid"), target: target), targetPid: 88, ownPid: 999,
                                        window: { (88, "Browser") }), .clear(fallback: "no-pid"))
    }

    func testRoleKindsAndActions() {
        XCTAssertEqual(AXRoles.kind(role: .button, subrole: nil), .button)
        XCTAssertEqual(AXRoles.kind(role: .link, subrole: nil), .link)
        XCTAssertEqual(AXRoles.kind(role: .checkBox, subrole: nil), .toggle)
    }
}
