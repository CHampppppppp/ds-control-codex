import COpus
import DSBase
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PadCodec
import VoiceCoil

/// A fake DualSense for tests: its controls keep a state, and every change goes to the runtime as a real USB 0x01
/// input report through the HID subscription, the same path production input takes. Element names follow the
/// GameController ones the tests were first written with (buttonMenu is Options, buttonOptions is Create).
final class FakePad {
    final class Button {
        fileprivate let bits: Buttons
        fileprivate weak var pad: FakePad?
        private(set) var value: Float = 0
        var isPressed: Bool { value > 0.5 }
        fileprivate init(_ bits: Buttons) { self.bits = bits }
        /// The controller reports continuously, so a changed control always reaches the runtime.
        func setValue(_ value: Float) { self.value = max(0, min(1, value)); pad?.send() }
    }
    final class Stick {
        fileprivate weak var pad: FakePad?
        private(set) var x: Float = 0, y: Float = 0
        func setValueForXAxis(_ x: Float, yAxis y: Float) { self.x = x; self.y = y; pad?.send() }
    }
    struct DPad { let up: Button, down: Button, left: Button, right: Button }
    let buttonA = Button(.cross), buttonB = Button(.circle), buttonX = Button(.square), buttonY = Button(.triangle)
    let leftShoulder = Button(.l1), rightShoulder = Button(.r1), leftTrigger = Button(.l2), rightTrigger = Button(.r2)
    let leftThumbstickButton: Button? = Button(.l3), rightThumbstickButton: Button? = Button(.r3)
    let buttonMenu = Button(.options), buttonOptions = Button(.create), buttonHome: Button? = Button(.ps)
    let touchpadButton = Button(.touchpad)
    let dpad = DPad(up: Button(.dpadUp), down: Button(.dpadDown), left: Button(.dpadLeft), right: Button(.dpadRight))
    let leftThumbstick = Stick(), rightThumbstick = Stick()
    var touches: [(Int, Int, Int)] = []
    var deliver: (HIDInputReport) -> Void = { _ in }
    /// Reports go out as Bluetooth 0x31 (sealed, control tag) instead of USB 0x01.
    var bluetooth = false
    /// Sensor clock ticks (3 MHz) added per report; 0 leaves the timestamp at 0.
    var clockStep: UInt32 = 0
    private var clock: UInt32 = 0
    private var holds = 0
    private var all: [Button] {
        [buttonA, buttonB, buttonX, buttonY, leftShoulder, rightShoulder, leftTrigger, rightTrigger, leftThumbstickButton!,
         rightThumbstickButton!, buttonMenu, buttonOptions, buttonHome!, touchpadButton, dpad.up, dpad.down, dpad.left, dpad.right]
    }
    init() {
        for button in all { button.pad = self }
        leftThumbstick.pad = self; rightThumbstick.pad = self
    }

    var state: (buttons: Buttons, l2: Float, r2: Float) {
        var buttons = Buttons()
        for button in all where button.isPressed { buttons.insert(button.bits) }
        return (buttons, leftTrigger.value, rightTrigger.value)
    }
    /// Sets every control from a snapshot (Desktop's names: .options is Create, .menu is Options).
    func set(_ sample: DesktopInput.Snapshot, r3: Bool) {
        let pairs: [(DesktopInput.Button, Button)] = [(.cross, buttonA), (.circle, buttonB), (.square, buttonX),
            (.triangle, buttonY), (.l1, leftShoulder), (.r1, rightShoulder), (.create, buttonOptions), (.options, buttonMenu),
            (.home, buttonHome!), (.l3, leftThumbstickButton!), (.up, dpad.up), (.down, dpad.down), (.left, dpad.left),
            (.right, dpad.right)]
        batch {
            for (name, button) in pairs { button.setValue(sample.buttons.contains(name) ? 1 : 0) }
            rightThumbstickButton!.setValue(r3 ? 1 : 0)
            leftTrigger.setValue(sample.l2); rightTrigger.setValue(sample.r2)
            leftThumbstick.setValueForXAxis(sample.leftX, yAxis: sample.leftY)
            rightThumbstick.setValueForXAxis(sample.rightX, yAxis: sample.rightY)
        }
    }
    /// Changes several controls in one report.
    func batch(_ body: () -> Void) { quietly(body); send() }
    /// Changes controls without a report; the next report carries them.
    func quietly(_ body: () -> Void) { holds += 1; body(); holds -= 1 }
    var bytes: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        let (buttons, l2, r2) = state
        func axis(_ value: Float) -> UInt8 { UInt8(max(0, min(255, (128 + value * 127).rounded()))) }
        bytes[0] = 1
        bytes[1] = axis(leftThumbstick.x); bytes[2] = axis(-leftThumbstick.y)
        bytes[3] = axis(rightThumbstick.x); bytes[4] = axis(-rightThumbstick.y)
        bytes[5] = UInt8((l2 * 255).rounded()); bytes[6] = UInt8((r2 * 255).rounded())
        let up = buttons.contains(.dpadUp), down = buttons.contains(.dpadDown)
        let left = buttons.contains(.dpadLeft), right = buttons.contains(.dpadRight)
        let hat: UInt8 = up ? (right ? 1 : left ? 7 : 0) : down ? (right ? 3 : left ? 5 : 4) : right ? 2 : left ? 6 : 8
        let bits: [(Int, UInt8, Buttons)] = [
            (8, 0x10, .square), (8, 0x20, .cross), (8, 0x40, .circle), (8, 0x80, .triangle),
            (9, 0x01, .l1), (9, 0x02, .r1), (9, 0x04, .l2), (9, 0x08, .r2),
            (9, 0x10, .create), (9, 0x20, .options), (9, 0x40, .l3), (9, 0x80, .r3),
            (10, 0x01, .ps), (10, 0x02, .touchpad)]
        bytes[8] = hat
        for (index, mask, button) in bits where buttons.contains(button) { bytes[index] |= mask }
        for index in 0..<4 { bytes[28 + index] = UInt8(truncatingIfNeeded: clock >> (8 * UInt32(index))) }
        bytes[33] = 0x80; bytes[37] = 0x80
        for (slot, point) in touches.prefix(2).enumerated() {
            let (id, x, y) = point, offset = 33 + slot * 4
            bytes[offset] = UInt8(id); bytes[offset+1] = UInt8(x & 255)
            bytes[offset+2] = UInt8((x >> 8) | ((y & 15) << 4)); bytes[offset+3] = UInt8(y >> 4)
        }
        return bytes
    }
    var report: HIDInputReport {
        guard bluetooth else { return HIDInputReport(bytes: bytes) }
        var packet = [UInt8](repeating: 0, count: 78)
        packet[0] = 0x31; packet[1] = 1
        packet.replaceSubrange(2..<65, with: bytes[1..<64])
        BluetoothSamples.seal(&packet)
        return HIDInputReport(reportID: 0x31, bytes: packet, transport: .bluetooth)
    }
    func send() { if holds == 0 { clock &+= clockStep; deliver(report) } }
    func touch(_ points: [(Int, Int, Int)]) { touches = points; send() }
}

/// Presses or releases a control and delivers the report at once.
func deliverPress(_ button: FakePad.Button, _ value: Float) { button.setValue(value) }

/// Bluetooth input reports as the controller sends them, sealed.
enum BluetoothSamples {
    static func packet(touch:Bool=false,face:UInt8=8,shoulders:UInt8=0,tag:UInt8=1)->[UInt8] {
        var bytes=[UInt8](repeating:0,count:78)
        bytes[0]=0x31;bytes[1]=tag
        for offset in 2...5 {bytes[offset]=128}
        bytes[9]=face;bytes[10]=shoulders;bytes[11]=touch ? 2:0
        bytes[34]=0x80;bytes[38]=0x80
        seal(&bytes)
        return bytes
    }
    static func seal(_ bytes:inout [UInt8]) {
        let checksum=crc(bytes.prefix(74))
        for index in 0..<4 {bytes[74+index]=UInt8(truncatingIfNeeded:checksum >> (index*8))}
    }
    /// CRC-32 of 0xa1 and the packet, worked out here and not by `BluetoothReport`, so that a mistake there is seen.
    static func crc(_ bytes:some Sequence<UInt8>) -> UInt32 {
        var crc:UInt32=0xFFFF_FFFF
        for byte in [0xa1]+Array(bytes) {
            crc ^= UInt32(byte)
            for _ in 0..<8 {crc=crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320:crc >> 1}
        }
        return ~crc
    }
}

enum TouchSamples {
    static func frame(_ x: Int, _ y: Int = 100, id: Int = 7) -> TouchpadInput.Frame {
        .contacts([.init(id: id, x: x, y: y)])
    }
    static func report(_ points: [(Int, Int, Int)], includesID: Bool = true) -> HIDInputReport {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 1; bytes[33] = 0x80; bytes[37] = 0x80
        for axis in 1...4 { bytes[axis] = 128 }; bytes[8] = 8
        for (slot, point) in points.enumerated() {
            let (id, x, y) = point, offset = 33 + slot * 4
            bytes[offset] = UInt8(id)
            bytes[offset+1] = UInt8(x & 255)
            bytes[offset+2] = UInt8((x >> 8) | ((y & 15) << 4))
            bytes[offset+3] = UInt8(y >> 4)
        }
        return .init(bytes: includesID ? bytes : Array(bytes.dropFirst()))
    }
    static func movement(_ output: [DesktopInput.Output]) -> [(Double, Double)] {
        output.compactMap { if case .move(let x, let y) = $0 { return (x,y) }; return nil }
    }
}

/// A controller microphone input report: id 0x31, mic flag, counter, one Opus packet of a tone padded to 71 bytes.
enum MicPacket {
    static func make(counter: UInt8) -> [UInt8] {
        let encoder = ds5_speaker_encoder_create()!
        defer { opus_encoder_destroy(encoder) }
        let tone = (0..<1024).map { Float(sin(Double($0) * 0.1) * 0.3) }
        var packet = [UInt8](repeating: 0, count: 71), second = [UInt8](repeating: 0, count: 31)
        precondition(ds5_speaker_encode_report(encoder, tone, &packet, &second))
        precondition(opus_packet_pad(&packet, 31, 71) == OPUS_OK)
        var report = [UInt8](repeating: 0, count: 78)
        report[0] = 0x31; report[1] = 0x02; report[2] = counter
        report.replaceSubrange(3..<74, with: packet)
        return report
    }
}
