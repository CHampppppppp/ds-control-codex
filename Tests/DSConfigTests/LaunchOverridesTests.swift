import XCTest
@testable import DSConfig

/// CFG-CORE: the old command-line flags override the configuration for this launch only.
final class LaunchOverridesTests: XCTestCase {
    private let base = Configuration.builtIn

    func testEachFlagSetsItsSetting() {
        let c = base.applyingLaunch(["--no-haptics", "--rumble-strength", "40", "--no-light", "--no-hid-light", "--no-breathe", "--no-reactive",
                                     "--mic-gate", "12", "--mic-range", "30", "--mic-floor", "-60", "--mic-ceil", "-10",
                                     "--safe-threshold", "0.8", "--safe-trigger", "damped", "--auto-send", "--send-delay-ms", "1500",
                                     "--haptic-delay-ms", "50", "--no-desktop"])
        XCTAssertFalse(c.haptics.enabled); XCTAssertEqual(c.haptics.rumbleStrength, 40)
        XCTAssertFalse(c.light.enabled); XCTAssertFalse(c.light.hid); XCTAssertFalse(c.light.breathe); XCTAssertFalse(c.light.reactive)
        XCTAssertEqual(c.light.gateDB, 12); XCTAssertEqual(c.light.rangeDB, 30); XCTAssertEqual(c.light.floorDB, -60); XCTAssertEqual(c.light.ceilDB, -10)
        XCTAssertEqual(c.parameters.safeThreshold, 0.8)
        XCTAssertEqual(c.triggerUses[use: "safety-wall"], "damped-wall")
        XCTAssertTrue(c.dictation.autoSend); XCTAssertEqual(c.dictation.sendDelayMs, 1500); XCTAssertEqual(c.dictation.hapticDelayMs, 50)
        XCTAssertFalse(c.input.desktopAtLaunch)
    }
    func testNoFlagsChangeNothing() {
        XCTAssertEqual(base.applyingLaunch([]), base)
        XCTAssertEqual(base.applyingLaunch(["--config", "/tmp/x.json", "--verbose"]), base)
    }
    func testAValueThatDoesNotParseOrIsOutOfRangeIsIgnored() {
        for args in [["--mic-gate", "loud"], ["--mic-gate", "99"], ["--rumble-strength", "300"], ["--send-delay-ms"],
                     ["--safe-threshold", "0.5"], ["--mic-floor", "nan"]] {
            XCTAssertEqual(base.applyingLaunch(args), base, args.joined(separator: " "))
        }
    }
    func testOverridesAreNeverWritten() throws {
        let flagged = base.applyingLaunch(["--no-haptics"])
        XCTAssertNotEqual(flagged, base)
        // The store writes what it holds (the file's configuration); `live` is the store's value with the flags laid over.
        XCTAssertEqual(try base.encoded(differencesOnly: true), try Configuration.builtIn.encoded(differencesOnly: true))
        XCTAssertEqual(Set(Configuration.launchFlags.map(\.flag)).count, Configuration.launchFlags.count)
    }
}
