import XCTest
import CoreGraphics
@testable import DSTesting
@testable import ds_pad

/// CFG-INPUT acceptance: with the shipped defaults, every frame comes out as before the change. A seeded minute of
/// controller input (all built-in gestures included: R3 + R2, L3 + L2, L1 + ↓ then R2, R1 held, L1 twice, sticks,
/// triggers) runs through the Session and through the whole coordinator; what they produce is hashed and compared with
/// the hash the same script gave on the commit before CFG-INPUT (3290f29).
final class DesktopReplayTests: XCTestCase {
    /// A small deterministic generator (no Foundation randomness: the script must be the same on every machine).
    struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state >> 33 }
        mutating func unit() -> Float { Float(next() % 10_000) / 10_000 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    /// Frames at 120 Hz: (snapshot, cause, time). Scripted gestures, then free play.
    static func script(seed: UInt64 = 7) -> [(DesktopInput.Snapshot, DesktopInput.Cause, Double)] {
        var frames: [(DesktopInput.Snapshot, DesktopInput.Cause, Double)] = []
        var t = 0.0
        var s = DesktopInput.Snapshot()
        func hold(_ seconds: Double) {
            let n = Int((seconds * 120).rounded())
            for _ in 0..<max(1, n) { t += 1.0 / 120; frames.append((s, .tick, t)) }
        }
        func change(_ edit: (inout DesktopInput.Snapshot) -> Void) {
            edit(&s); t += 0.001; frames.append((s, .input, t))
        }
        func r3(_ down: Bool) { t += 0.001; s.actualR3 = down; frames.append((s, .r3(down), t)) }
        // The desktop switch twice (off, on), the stick lock twice.
        for _ in 0..<2 {
            r3(true); hold(0.05); change { $0.r2 = 0.6 }; hold(0.03); change { $0.r2 = 1 }; hold(0.1)
            change { $0.r2 = 0 }; hold(0.05); r3(false); hold(0.2)
        }
        for _ in 0..<2 {
            change { $0.buttons.insert(.l3) }; hold(0.05); change { $0.l2 = 1 }; hold(0.1)
            change { $0.l2 = 0 }; change { $0.buttons.remove(.l3) }; hold(0.3)
        }
        // The Return guard: L1 + ↓ arms, R2 pressed to the end sends.
        change { $0.buttons.insert(.l1) }; hold(0.05); change { $0.buttons.insert(.down) }; hold(0.05)
        change { $0.buttons.remove(.down) }; change { $0.buttons.remove(.l1) }; hold(0.1)
        change { $0.r2 = 0.5 }; hold(0.05); change { $0.r2 = 1 }; hold(0.1); change { $0.r2 = 0 }; hold(0.3)
        // R1 held (switcher), L1 twice, Options held, a few taps.
        change { $0.buttons.insert(.r1) }; hold(0.4); change { $0.buttons.insert(.right) }; change { $0.buttons.remove(.right) }
        hold(0.1); change { $0.buttons.remove(.r1) }; hold(0.3)
        for _ in 0..<2 { change { $0.buttons.insert(.l1) }; hold(0.05); change { $0.buttons.remove(.l1) }; hold(0.08) }
        hold(0.4)
        change { $0.buttons.insert(.create) }; hold(0.7); change { $0.buttons.remove(.create) }; hold(0.3)
        // Free play: sticks wander, triggers move, face keys and the d-pad come and go (never PS or R3).
        var rng = Seeded(state: seed)
        let keys: [DesktopInput.Button] = [.cross, .circle, .square, .triangle, .l1, .r1, .up, .down, .left, .right, .l3, .create, .options]
        for _ in 0..<400 {
            switch rng.below(6) {
            case 0: let k = keys[rng.below(keys.count)]
                change { if $0.buttons.contains(k) { $0.buttons.remove(k) } else { $0.buttons.insert(k) } }
            case 1: change { $0.leftX = rng.unit() * 2 - 1; $0.leftY = rng.unit() * 2 - 1 }
            case 2: change { $0.rightX = rng.unit() * 2 - 1; $0.rightY = rng.unit() * 2 - 1 }
            case 3: change { $0.l2 = rng.below(3) == 0 ? 1 : rng.unit() * 0.9 }
            case 4: change { $0.r2 = rng.below(3) == 0 ? 1 : rng.unit() * 0.9 }
            default: change { $0.leftX = 0; $0.leftY = 0; $0.rightX = 0; $0.rightY = 0; $0.l2 = 0; $0.r2 = 0 }
            }
            hold(Double(rng.below(30) + 1) / 120)
        }
        change { $0 = .init() }; hold(0.5)
        return frames
    }

    static func fnv(_ lines: [String]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in lines.joined(separator: "\n").utf8 { h ^= UInt64(byte); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
    /// UUIDs and tokens differ run to run; everything else must not.
    /// AC-CORE: the desktop keys, mouse buttons and pad buttons moved into the configuration library; their reflected
    /// names are mapped back, so the golden recorded before the move still pins every event byte for byte.
    static func stable(_ text: String) -> String {
        text.replacingOccurrences(of: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}", with: "U", options: .regularExpression)
            .replacingOccurrences(of: "DSConfig.DeskKey.", with: "ds_pad.DesktopInput.Key.")
            .replacingOccurrences(of: "DSConfig.DeskMouse.", with: "ds_pad.DesktopInput.Mouse.")
            .replacingOccurrences(of: "DSConfig.PadButton.", with: "ds_pad.DesktopInput.Button.")
            .replacingOccurrences(of: "DSConfig.KeyTable.Shortcut.", with: "ds_pad.KeyboardOutput.Shortcut.")
            .replacingOccurrences(of: "DSConfig.KeyTable.Symbol.", with: "ds_pad.KeyboardOutput.Symbol.")
            // XP-106 to XP-108: the session's types moved into DSRuntime; only their module's name changed.
            .replacingOccurrences(of: "DSRuntime.", with: "ds_pad.")
    }

    func sessionTrace(_ configuration: Configuration) -> [String] {
        var session = Desktop.Session(configuration: configuration)
        var lines = session.begin(.init(), at: 0).map { Self.stable("\($0)") }
        for (snapshot, cause, time) in Self.script() {
            let out = session.receive(snapshot, cause: cause, at: time, generation: session.generation)
            if !out.isEmpty { lines.append(String(format: "%.3f ", time) + out.map { Self.stable("\($0)") }.joined(separator: " ")) }
        }
        return lines
    }

    func coordinatorTrace(_ configuration: Configuration) -> [String] {
        var lines: [String] = []
        // A posted move's deltas are what macOS makes of it against the screens attached now (a pointer at an edge is
        // clamped), so they differ from Mac to Mac and day to day; the Session trace above pins the moves themselves.
        let moves: Set<CGEventType> = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        func describe(_ e: CGEvent) -> String {
            let delta = moves.contains(e.type) ? "" : "\(e.getIntegerValueField(.mouseEventDeltaX)),\(e.getIntegerValueField(.mouseEventDeltaY))"
            // Bit 0x20000000 is set by the system on posting mouse and scroll events, depending on the machine's state at
            // that moment (seen come and go between runs of the same commit); the modifier bits are what the program sets.
            // Bit 0x100 (the system's "not coalesced" mark) comes and goes the same way: seen on every scroll event of a
            // failing run and on none of a passing one, same commit, same script (UNIFY, 2026-11-25).
            let flags = e.flags.rawValue & ~UInt64(0x2000_0000) & ~UInt64(0x100)
            return "\(e.type.rawValue):\(e.getIntegerValueField(.keyboardEventKeycode)):\(flags):\(delta):\(e.getIntegerValueField(.scrollWheelEventDeltaAxis1)),\(e.getIntegerValueField(.scrollWheelEventDeltaAxis2))"
        }
        let savedPost = Desktop.postEvent, savedAllowed = Desktop.outputAllowed, savedDry = Desktop.dryRun
        defer { Desktop.postEvent = savedPost; Desktop.outputAllowed = savedAllowed; Desktop.dryRun = savedDry }
        var now = 0.0
        // Only what this replay posts: work other tests left on background queues may post through the same hook.
        let me = Thread.current
        Desktop.postEvent = { if Thread.current == me { lines.append(String(format: "%.3f ", now) + describe($0)) } }
        Desktop.outputAllowed = { true }; Desktop.dryRun = false
        let keyboard = KeyboardOutput(configuration: configuration, post: { lines.append(String(format: "%.3f k", now) + describe($0)) })
        let c = Desktop.InputCoordinator(configuration: configuration, keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                         sessionAvailable: { true }, notifications: false)
        c.begin(.init(), at: 0)
        for (snapshot, cause, time) in Self.script() { now = time; c.receive(snapshot, cause: cause, at: time) }
        c.end(at: now + 0.1)
        return lines
    }

    /// Recorded on 3290f29 (before CFG-INPUT) with this same script. The coordinator's was re-recorded there on
    /// 2026-11-25 once move deltas and the system's 0x20000000 flag bit were left out of its trace (the old value, 3c23c32924870837, held only on the screens
    /// it was recorded with; 3290f29 itself gave another hash later).
    static let sessionGolden = "42cffa0d97342235"
    static let coordinatorGolden = "8c9e45c02338217a"

    func testDefaultsReplayFrameForFrame() {
        let session = sessionTrace(.builtIn), coordinator = coordinatorTrace(.builtIn)
        XCTAssertGreaterThan(session.count, 100)
        XCTAssertGreaterThan(coordinator.count, 100)
        if ProcessInfo.processInfo.environment["DS_REPLAY_DUMP"] != nil {
            if let file = ProcessInfo.processInfo.environment["DS_REPLAY_FILE"] { try? coordinator.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8) }
            print("REPLAY session \(Self.fnv(session)) \(session.count) coordinator \(Self.fnv(coordinator)) \(coordinator.count)")
        }
        XCTAssertEqual(Self.fnv(session), Self.sessionGolden)
        if Self.fnv(coordinator) != Self.coordinatorGolden {
            // Kept for a look: diff it against a passing run (DS_REPLAY_DUMP=1 DS_REPLAY_FILE=…).
            let file = NSTemporaryDirectory() + "ds-replay-coordinator-\(Self.fnv(coordinator)).txt"
            try? coordinator.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
            XCTFail("coordinator replay \(Self.fnv(coordinator)) ≠ \(Self.coordinatorGolden); trace at \(file)")
        }
    }
    /// The replay notices a change: a steeper curve or a lower press threshold moves the hash.
    func testTheReplaySeesTheFeelParameters() {
        let golden = Self.sessionGolden
        XCTAssertNotEqual(Self.fnv(sessionTrace(ConfigFixture.value(#""parameters":{"cursorCurve":3}"#))), golden)
        // A trigger at 0.4: under the shipped press threshold (0.5), past a lowered one (0.3).
        for (threshold, fires) in [("", false), (#","parameters":{"pressThreshold":0.3}"#, true)] {
            var session = Desktop.Session(configuration: ConfigFixture.value(#""base":{"l2":"copy"}"# + threshold))
            _ = session.begin(.init(), at: 0)
            let out = session.receive(.init(l2: 0.4), cause: .input, at: 0.1, generation: session.generation)
            XCTAssertEqual(out.contains { if case .configured("l2", .copy, _) = $0 { return true }; return false }, fires, threshold)
        }
        XCTAssertNotEqual(Self.fnv(sessionTrace(ConfigFixture.value(#""parameters":{"swapSticks":true}"#))), golden)
    }
}
