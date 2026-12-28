import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// AC-COVER B4: the library's copy of the built-in cues and trigger presets (`ShippedHaptics+Data.swift`) is exactly
/// what the App plays. When a built-in cue or preset changes this fails; regenerate with
/// `DS_WRITE_SHIPPED_HAPTICS=1 swift test --filter ShippedHapticsGoldenTests` and commit the file.
final class ShippedHapticsGoldenTests: XCTestCase {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/DSConfig/ShippedHaptics+Data.swift")

    static func fromApp() throws -> ShippedHaptics {
        var cues: [String: ShippedHaptics.Cue] = [:]
        for name in HapticCueRouting.builtInCoilCues {
            let preset = try? HapticPresets.builtIn.preset(named: name)
            let sound = try HapticCueRouting.render(cue: name, feel: "rubber", strength: 1, pan: 0, haptics: Configuration.Haptics())
            cues[name] = .init(kind: preset == nil ? "grains" : "preset", milliseconds: Int((Double(sound.L.count) / 48).rounded()),
                               definition: HapticBuiltInCues.definition(name))
        }
        var triggers: [String: TriggerZoneEffect] = [:]
        for name in TriggerUse.builtIn {
            guard let trigger = try HapticPresets.builtIn.preset(named: name).trigger else { continue }
            triggers[name] = TriggerZoneEffect(trigger)
        }
        return ShippedHaptics(cues: cues, triggers: triggers)
    }

    func testCommittedDataMatchesTheApp() throws {
        let app = try Self.fromApp()
        if ProcessInfo.processInfo.environment["DS_WRITE_SHIPPED_HAPTICS"] == "1" {
            try app.shippedSource().write(to: Self.file, atomically: true, encoding: .utf8)
            return
        }
        XCTAssertEqual(sameNumbers(try String(contentsOf: Self.file, encoding: .utf8)), sameNumbers(app.shippedSource()),
                       "Sources/DSConfig/ShippedHaptics+Data.swift is out of date: run `DS_WRITE_SHIPPED_HAPTICS=1 swift test --filter ShippedHapticsGoldenTests` and commit it")
        // Read back, it is the same data (every copy passes the configuration's checks).
        XCTAssertEqual(ShippedHaptics.shipped, try ShippedHaptics(json: Data(app.json().utf8)))
        XCTAssertEqual(Set(ShippedHaptics.shipped.cues.keys), Set(ConfigNames.shipped.coilCues))
        XCTAssertEqual(Set(ShippedHaptics.shipped.triggers.keys), Set(ConfigNames.shipped.triggerPresets))
    }

    /// A copy plays what the original sends: a preset's bytes are the old trigger's.
    func testPresetBytesAreTheApps() throws {
        for name in TriggerUse.builtIn {
            XCTAssertEqual(ShippedHaptics.shipped.triggers[name]?.bytes(), try HapticPresets.builtIn.preset(named: name).triggerBytes(), name)
        }
    }
}
