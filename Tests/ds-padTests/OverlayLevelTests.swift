import AppKit
import XCTest
@testable import ds_pad

/// PF-03: the loadout, the floating keyboard and the pick island share one level, above full-screen apps.
final class OverlayLevelTests: XCTestCase {
    func testAboveFullScreenAndCapturedDisplays() {
        XCTAssertGreaterThan(OverlayLevel.top.rawValue, Int(CGShieldingWindowLevel()))
        XCTAssertGreaterThan(OverlayLevel.top, .screenSaver)
        XCTAssertGreaterThan(OverlayLevel.top, .popUpMenu)
        XCTAssertLessThan(OverlayLevel.top.rawValue, Int(CGWindowLevelForKey(.cursorWindow)), "the pointer stays on top")
        XCTAssertTrue(OverlayLevel.behavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]))
        XCTAssertFalse(OverlayLevel.behavior.contains(.stationary), "after one full-screen app is closed, it is not seen over any other")
        XCTAssertFalse(OverlayLevel.behavior.contains(.moveToActiveSpace), "showing never moves the person to another Space")
    }

    /// AIDA, Snap Memo and the guide come up only over an app that fills the screen above them.
    func testWorkedInPanelsRiseOnlyOverAFullScreenApp() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117), shield = Int(CGShieldingWindowLevel())
        func level(_ at: Int, _ frame: CGRect? = nil, owner: pid_t = 7, alpha: Double = 1) -> Int {
            OverlayLevel.panel(over: [.init(level: at, frame: frame ?? screen, owner: owner, alpha: alpha)], front: 7, screen: screen).rawValue
        }
        let floating = NSWindow.Level.floating.rawValue
        XCTAssertEqual(OverlayLevel.panel(over: [], front: nil, screen: screen), .floating)
        XCTAssertEqual(level(0), floating, "full screen on a Space of its own")
        XCTAssertEqual(level(25), 26)
        XCTAssertEqual(level(25, CGRect(x: 0, y: 32, width: 1728, height: 1085)), 26, "below the notch")
        XCTAssertEqual(level(shield), OverlayLevel.top.rawValue)
        XCTAssertEqual(level(Int(Int32.max)), OverlayLevel.top.rawValue, "never over the pointer")
        XCTAssertEqual(level(25, CGRect(x: 0, y: 0, width: 1728, height: 33)), floating, "a menu bar")
        XCTAssertEqual(level(1000, CGRect(x: 1728, y: 0, width: 1728, height: 1117)), floating, "on the other screen")
        XCTAssertEqual(level(1000, owner: 8), floating, "a tool's clear window over everything, or the Dock's")
        XCTAssertEqual(level(1000, alpha: 0), floating)
    }

    func testPanelWearsIt() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        OverlayLevel.wear(panel, worked: false)
        XCTAssertEqual(panel.level, OverlayLevel.top)
        XCTAssertEqual(panel.collectionBehavior, OverlayLevel.behavior)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.hidesOnDeactivate)
    }
}
