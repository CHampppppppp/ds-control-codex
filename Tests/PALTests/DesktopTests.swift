import XCTest
import PAL
import PALTesting

/// XP-109: the coordinate arithmetic every system shares, and the fake desktop the runtime's tests run against.
final class DesktopTests: XCTestCase {
    // A laptop screen at 200 % with a 4K monitor at 150 % to its right and a small one at 100 % above it, as Windows
    // lays them out in physical pixels (the origin is the primary screen's top-left corner).
    private let laptop = Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 2880, height: 1800),
                                visibleFrame: CGRect(x: 0, y: 0, width: 2880, height: 1704), unitsPerPoint: 2, isPrimary: true)
    private let monitor = Screen(id: 2, frame: CGRect(x: 2880, y: -360, width: 3840, height: 2160), unitsPerPoint: 1.5)
    private let small = Screen(id: 3, frame: CGRect(x: 400, y: -1024, width: 1280, height: 1024))
    private var mixed: [Screen] { [laptop, monitor, small] }

    func testAPointBelongsToTheScreenThatContainsIt() {
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 10, y: 10), in: mixed)?.id, 1)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 3000, y: -300), in: mixed)?.id, 2)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 500, y: -5), in: mixed)?.id, 3)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 6719, y: 1799), in: mixed)?.id, 2, "the last pixel of the monitor")
    }

    func testASharedEdgeHasOneOwner() {
        // x = 2880 is the monitor's first column, not the laptop's last; y = 0 at x = 500 is the laptop's first row.
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 2880, y: 100), in: mixed)?.id, 2)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 2879.5, y: 100), in: mixed)?.id, 1)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 500, y: 0), in: mixed)?.id, 1)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 500, y: -0.5), in: mixed)?.id, 3)
        for screens in [mixed, mixed.reversed()] {
            XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 2880, y: 0), in: Array(screens))?.id, 2, "whatever the order")
        }
    }

    func testAPointOffEveryScreenGoesToTheNearestOne() {
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: -50, y: 900), in: mixed)?.id, 1)
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 2000, y: -200), in: mixed)?.id, 1, "above the laptop, right of the small one: the laptop is 200 away, the small one 320")
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 1700, y: -100), in: mixed)?.id, 3, "20 from the small one, 100 from the laptop")
        XCTAssertEqual(ScreenGeometry.screen(at: CGPoint(x: 9000, y: 5000), in: mixed)?.id, 2)
        XCTAssertNil(ScreenGeometry.screen(at: .zero, in: []))
    }

    func testClampingKeepsAPointOnTheDesktop() {
        XCTAssertEqual(ScreenGeometry.clamped(CGPoint(x: 100, y: 100), to: mixed), CGPoint(x: 100, y: 100))
        XCTAssertEqual(ScreenGeometry.clamped(CGPoint(x: -50, y: 900), to: mixed), CGPoint(x: 0, y: 900))
        XCTAssertEqual(ScreenGeometry.clamped(CGPoint(x: 9000, y: 5000), to: mixed), CGPoint(x: 6719, y: 1799))
        XCTAssertEqual(ScreenGeometry.clamped(CGPoint(x: 1700, y: -100), to: mixed), CGPoint(x: 1679, y: -100))
        XCTAssertEqual(ScreenGeometry.clamped(CGPoint(x: 5, y: 5), to: []), CGPoint(x: 5, y: 5))
    }

    func testPointsAndDesktopUnitsFollowEachScreensScale() {
        XCTAssertEqual(ScreenGeometry.units(points: 44, on: laptop), 88)
        XCTAssertEqual(ScreenGeometry.units(points: 44, on: monitor), 66)
        XCTAssertEqual(ScreenGeometry.units(points: 44, on: small), 44)
        XCTAssertEqual(ScreenGeometry.points(units: 66, on: monitor), 44)
    }

    func testAppKitsRectanglesTurnOver() {
        // macOS, in points: a 1512 × 982 built-in screen, and a 1920 × 1080 one above and to the right of it, which
        // AppKit gives as origin (1512, 300) — its bottom edge 300 above the primary screen's bottom edge.
        XCTAssertEqual(ScreenGeometry.fromBottomLeft(CGRect(x: 0, y: 0, width: 1512, height: 982), primaryHeight: 982),
                       CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertEqual(ScreenGeometry.fromBottomLeft(CGRect(x: 1512, y: 300, width: 1920, height: 1080), primaryHeight: 982),
                       CGRect(x: 1512, y: -398, width: 1920, height: 1080))
        // A window 100 below the top of the primary screen.
        XCTAssertEqual(ScreenGeometry.fromBottomLeft(CGRect(x: 40, y: 482, width: 600, height: 400), primaryHeight: 982).minY, 100)
    }

    func testVector() {
        XCTAssertEqual(Vector.zero, Vector(dx: 0, dy: 0))
        var moved = Vector.zero; moved.dx += 3; moved.dy -= 2
        XCTAssertEqual(moved, Vector(dx: 3, dy: -2))
    }

    // MARK: the fakes

    func testFakeScreensReportEveryChangeUntilCancelled() {
        let screens = FakeScreens()
        XCTAssertEqual(screens.primary?.id, 1)
        XCTAssertEqual(screens.screen(at: CGPoint(x: 5000, y: 5))?.id, 1)
        var changes = 0
        let cancel = screens.onChange { changes += 1 }
        screens.set(mixed)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(screens.all.map(\.id), [1, 2, 3])
        XCTAssertEqual(screens.screen(at: CGPoint(x: 5000, y: 5))?.id, 2)
        cancel.cancel(); cancel.cancel()
        screens.set([laptop])
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(screens.listeners, 0)
    }

    func testFakeAppsComeForwardStartAndQuit() {
        let apps = FakeDesktopApps(installed: [InstalledApp(id: "org.example.notes", name: "Notes"),
                                               InstalledApp(id: "org.example.browser", name: "Browser", location: "/Applications/Browser.app")])
        XCTAssertEqual(apps.installed().map(\.name), ["Browser", "Notes"])
        XCTAssertNil(apps.current)
        var fronts: [String?] = [], exits: [String] = []
        let watching = apps.onChange { fronts.append($0?.id) }
        _ = apps.onExit { exits.append($0.id) }

        XCTAssertTrue(apps.launch("org.example.notes"))
        XCTAssertEqual(apps.current?.name, "Notes")
        XCTAssertTrue(apps.launch("org.example.browser"))
        XCTAssertTrue(apps.launch("org.example.notes"), "running already: brought forward, not started twice")
        XCTAssertEqual(apps.running().count, 2)
        XCTAssertEqual(fronts, ["org.example.notes", "org.example.browser", "org.example.notes"])
        XCTAssertFalse(apps.launch("org.example.missing"))

        let browser = apps.running()[1]
        apps.refused = ["org.example.browser"]
        XCTAssertFalse(apps.activate(browser), "the system may refuse to bring a window forward")
        XCTAssertEqual(apps.current?.id, "org.example.notes")
        apps.refused = []
        XCTAssertTrue(apps.activate(browser))
        XCTAssertTrue(apps.switchApplication(forward: true))
        XCTAssertEqual(apps.current?.id, "org.example.notes")
        XCTAssertTrue(apps.switchWindow(forward: false))

        apps.quit(apps.running()[0])
        XCTAssertEqual(exits, ["org.example.notes"])
        XCTAssertEqual(apps.current?.id, "org.example.browser", "what was behind comes to the front")
        XCTAssertFalse(apps.switchApplication(forward: true), "only one left")
        watching.cancel()
        apps.bring(nil)
        XCTAssertEqual(fronts.count, 6, "nothing after the cancel")
        XCTAssertEqual(apps.asked.suffix(3), ["app +", "window -", "app +"])
    }

    func testFakeSessionKeepsOrderAndSaysWhetherItIsInFront() {
        let session = FakeSession()
        var first: [SessionEvent] = [], second: [SessionEvent] = []
        let one = session.subscribe { first.append($0) }
        _ = session.subscribe { second.append($0) }
        XCTAssertTrue(session.isActive)
        session.send(.locked); XCTAssertFalse(session.isActive)
        session.send(.willSleep); session.send(.didWake); XCTAssertFalse(session.isActive, "awake but still locked")
        session.send(.unlocked); XCTAssertTrue(session.isActive)
        one.cancel()
        session.send(.switchedAway); XCTAssertFalse(session.isActive)
        session.send(.switchedBack); session.send(.screensChanged); session.send(.willQuit)
        XCTAssertEqual(first, [.locked, .willSleep, .didWake, .unlocked])
        XCTAssertEqual(second, session.sent)
        XCTAssertEqual(second.count, 8)
    }
}
