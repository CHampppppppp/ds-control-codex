import DSBase
import DSProtocol
import DSRuntime
import Foundation
import PAL
import VoiceCoil

/// PICK-GUARD test support. CONSTRUCTED samples, not recordings: a seeded generator that moves like a hand would
/// (sensor clock with jitter, 8-bit analog values with small random wobble, gyro and accelerometer tremor), and
/// encoders for real USB 0x01 / Bluetooth 0x31 report bytes. Forgeries are this generator with one property broken.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func gauss(_ sd: Double) -> Double {
        let u = max(Double.random(in: 0..<1, using: &self), 1e-12), v = Double.random(in: 0..<1, using: &self)
        return sd * (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

/// One frame of controller state in the report's own units.
struct Frame {
    var sensor: UInt32
    var host: Double
    /// Bytes as they go in the report: 0…255, 128 centred, y down.
    var lx: UInt8 = 128, ly: UInt8 = 128, rx: UInt8 = 128, ry: UInt8 = 128, l2: UInt8 = 0, r2: UInt8 = 0
    /// Raw int16 sensor counts (with no calibration: gyro 16.384 per °/s, accelerometer 8192 per g).
    var gyro: SIMD3<Int16> = .zero, accel: SIMD3<Int16> = [0, 8192, 0]

    var usb: [UInt8] {
        var b = [UInt8](repeating: 0, count: 64)
        b[0] = 1; b[1] = lx; b[2] = ly; b[3] = rx; b[4] = ry; b[5] = l2; b[6] = r2; b[8] = 0x08
        func put(_ value: Int16, _ at: Int) { let u = UInt16(bitPattern: value); b[at] = UInt8(u & 0xFF); b[at + 1] = UInt8(u >> 8) }
        for i in 0..<3 { put(gyro[i], 16 + 2 * i); put(accel[i], 22 + 2 * i) }
        for i in 0..<4 { b[28 + i] = UInt8((sensor >> (8 * UInt32(i))) & 0xFF) }
        b[33] = 0x80; b[37] = 0x80
        return b
    }
    /// The same state as a sealed Bluetooth 0x31 control report.
    var bluetooth: [UInt8] {
        var packet = [UInt8](repeating: 0, count: BluetoothReport.length)
        packet[0] = BluetoothReport.id; packet[1] = 0x01
        packet.replaceSubrange(2..<65, with: usb.dropFirst())
        let crc = BluetoothSamples.crc(packet.dropLast(4))
        for i in 0..<4 { packet[packet.count - 4 + i] = UInt8(truncatingIfNeeded: crc >> (8 * UInt32(i))) }
        return packet
    }
    func raw(_ transport: ControllerTransport) -> HIDConnection.RawReport {
        let bytes = transport == .bluetooth ? bluetooth : usb
        let id = UInt32(bytes[0])
        return .init(report: HIDInputReport(reportID: id, bytes: bytes, transport: transport == .remote ? .usb : transport),
                     transport: transport, host: host)
    }
}

/// A hand doing the gesture: rest, then both sticks pushed and both triggers squeezed (L2 a few reports before R2),
/// then held for `holdSeconds`.
struct Hand {
    var rng: SplitMix
    var rate = 250.0
    var transport: ControllerTransport = .usb
    var sensor: UInt32 = 1_000_000
    var host = 100.0
    init(seed: UInt64) { rng = SplitMix(state: seed) }

    static func stickBytes(_ degrees: Double, _ magnitude: Double) -> (UInt8, UInt8) {
        let radians = degrees * .pi / 180
        let x = sin(radians) * magnitude, up = cos(radians) * magnitude
        func byte(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (128 + v * 127).rounded()))) }
        return (byte(x), byte(-up))
    }

    /// The next report's clock: one step at the rate, with a few ticks of jitter.
    mutating func advance() -> (UInt32, Double) {
        let ticks = 3_000_000 / rate
        let step = UInt32(max(1, ticks + rng.gauss(ticks * 0.01)))
        sensor &+= step
        host += Double(step) / 3_000_000 + rng.gauss(0.0002)
        return (sensor, host)
    }

    /// The whole gesture as frames.
    mutating func gesture(left: Double, right: Double, holdSeconds: Double = 2.4, magnitude: Double = 0.95) -> [Frame] {
        var frames: [Frame] = []
        let approach = Int(0.4 * rate), hold = Int(holdSeconds * rate)
        var walk = (lx: 0.0, ly: 0.0, rx: 0.0, ry: 0.0, l2: 0.0, r2: 0.0)
        for index in 0..<(approach + hold) {
            let (sensor, host) = advance()
            var frame = Frame(sensor: sensor, host: host)
            let push = min(1, Double(index) / Double(approach / 2))
            // L2 starts squeezing a little before R2.
            let l2 = min(1, Double(index) / Double(approach)) * 0.5
            let r2 = min(1, max(0, Double(index - 6)) / Double(approach)) * 0.5
            func wobble(_ value: inout Double) { value = 0.9 * value + rng.gauss(0.8) }
            wobble(&walk.lx); wobble(&walk.ly); wobble(&walk.rx); wobble(&walk.ry); wobble(&walk.l2); wobble(&walk.r2)
            let (lx, ly) = Self.stickBytes(left, magnitude * push), (rx, ry) = Self.stickBytes(right, magnitude * push)
            func add(_ base: UInt8, _ w: Double) -> UInt8 { UInt8(max(0, min(255, (Double(base) + w).rounded()))) }
            frame.lx = add(lx, walk.lx); frame.ly = add(ly, walk.ly); frame.rx = add(rx, walk.rx); frame.ry = add(ry, walk.ry)
            frame.l2 = add(UInt8(l2 * 255), walk.l2); frame.r2 = add(UInt8(r2 * 255), walk.r2)
            frame.gyro = [Int16(rng.gauss(1.5) * 16.384), Int16(rng.gauss(1.5) * 16.384), Int16(rng.gauss(1.0) * 16.384)]
            frame.accel = [Int16(rng.gauss(0.01) * 8192), Int16(8192 + rng.gauss(0.01) * 8192), Int16(rng.gauss(0.01) * 8192)]
            frames.append(frame)
        }
        return frames
    }
}

/// A `PhysicalConfirm` on a fake controller and clock; reports go in with `feed`.
final class ConfirmRig {
    var link: ControllerTransport? = .usb
    var forwarding = false
    var now = 100.0
    var emitted: [String] = []
    var observers = 0
    /// The one-shot timers asked for (the request's time limit), in order; `fire()` runs those that are due.
    var timers: [(at: Double, action: () -> Void, cancelled: Bool)] = []
    var targets: [Int] = []
    var outcomes: [PhysicalConfirm.Outcome] = []
    /// The refused holds the service kept (never written to disk here).
    var kept: [PhysicalConfirm.Evidence] = []
    private(set) var confirm: PhysicalConfirm!

    /// `shared`: drive `PhysicalConfirm.shared` (what the input coordinator and the bridge use); `reset()` afterwards.
    init(targets: [Int] = [2, 6], shared: Bool = false) {
        self.targets = targets
        let environment = PhysicalConfirm.Environment(
            link: { [unowned self] in self.link }, forwarding: { [unowned self] in forwarding },
            observe: { [unowned self] _ in observers += 1; return { [unowned self] in observers -= 1 } },
            now: { [unowned self] in now }, every: { _, _ in {} },
            emit: { [unowned self] in emitted.append($0) }, log: { _ in },
            random: { [unowned self] bound in self.targets.isEmpty ? Int.random(in: 0..<bound) : self.targets.removeFirst() % bound },
            keep: { [unowned self] in kept.append($0) },
            after: { [unowned self] delay, action in
                let index = timers.count
                timers.append((now + delay, action, false))
                return { [unowned self] in timers[index].cancelled = true }
            })
        if shared { confirm = PhysicalConfirm.shared; confirm.environment = environment }
        else { confirm = PhysicalConfirm(environment: environment) }
    }
    private let before: PhysicalConfirm.Environment = PhysicalConfirm.shared.environment
    /// Puts `PhysicalConfirm.shared` back on the environment it had, with nothing pending.
    func reset() { confirm.cancel(); letGo(); if confirm === PhysicalConfirm.shared { confirm.environment = before } }
    /// The hand lets go: one report with the sticks centred and the triggers out.
    func letGo() {
        now += 0.01
        confirm.receive(Frame(sensor: 9_000_000, host: now).raw(link ?? .usb))
    }
    @discardableResult func start(hold: Double = 2, timeout: Double = 15, subject: String = "test") -> UUID? {
        confirm.request(.init(prompt: "lab.confirm.trial.title", subject: subject, hold: hold, timeout: timeout)) { [unowned self] in
            outcomes.append($0)
        }
    }
    func feed(_ frames: [Frame], as transport: ControllerTransport? = nil) {
        for frame in frames {
            guard outcomes.isEmpty else { return }
            now = frame.host
            confirm.receive(frame.raw(transport ?? link ?? .usb))
        }
    }
    /// Runs the timers that are due by now (each once).
    func fire() {
        for index in timers.indices where !timers[index].cancelled && timers[index].at <= now {
            timers[index].cancelled = true
            timers[index].action()
        }
    }
    var outcome: PhysicalConfirm.Outcome? { outcomes.first }
    var failure: PhysicalConfirm.Failure? { if case .untrusted(let failure)? = outcome { return failure }; return nil }
    var proof: PhysicalConfirm.Proof? { if case .confirmed(let proof)? = outcome { return proof }; return nil }
}
