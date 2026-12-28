// 2026-12-22 (XP-310): a USB keyboard that only DS Control presses, served over USB/IP on this computer like the
// controller's microphone (USBIPMicrophone.swift). Doubao 1.2 takes its hold-to-talk key only from real keyboards: a
// key sent with SendInput carries the injected flag, which it skips. Through usbip-win2 this keyboard is hardware to
// Windows, so the key it holds is a real one.
//
// The device and the protocol only, without sockets: a boot keyboard, one interrupt IN endpoint of 8-byte reports.
// Windows keeps a transfer waiting on the endpoint; it is answered when a report changes.
import Foundation

package final class USBIPKeyboard: @unchecked Sendable {
    package static let busID = "1-2"   // not the microphone's: usbip-win2 keeps its attachments by host and bus id

    private let lock = NSLock()
    /// Interrupt transfers waiting for a report, in order.
    private var waiting: [UInt32] = []
    /// Reports not yet sent, in order.
    private var reports: [[UInt8]] = []
    private var configured = false

    package init() {}

    // MARK: Descriptors

    package static let device: [UInt8] = [
        18, 1, 0x00, 0x02, 0, 0, 0, 64,
        0x09, 0x12, 0x02, 0x00,          // pid.codes test VID 0x1209, PID 0x0002: a device of this computer only
        0x01, 0x01, 1, 2, 3, 1,          // with a serial number: without one Windows takes every new connection for a new device
    ]
    package static let report: [UInt8] = [
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
        0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0x95, 0x05, 0x75, 0x01,
        0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x91, 0x02, 0x95, 0x01, 0x75, 0x03, 0x91, 0x01, 0x95, 0x06,
        0x75, 0x08, 0x15, 0x00, 0x25, 0x65, 0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00, 0xC0,
    ]
    static var hid: [UInt8] { [9, 0x21, 0x11, 0x01, 0, 1, 0x22, UInt8(report.count), 0] }
    package static var configuration: [UInt8] {
        let body: [UInt8] = [9, 4, 0, 0, 1, 3, 1, 1, 0] + hid + [7, 5, 0x81, 0x03, 8, 0, 1]
        let total = 9 + body.count
        return [9, 2, UInt8(total), 0, 1, 1, 0, 0xA0, 50] + body
    }
    static func string(_ index: UInt8) -> [UInt8]? {
        let text: String
        switch index {
        case 0: return [4, 3, 0x09, 0x04]
        case 1: text = "DS Control"
        case 2: text = "DS Control Voice Key"                           // l10n: data (a USB device's name, as Windows lists it)
        case 3: text = "DSC-KEY"
        default: return nil
        }
        let units = Array(text.utf16)
        return [UInt8(2 + units.count * 2), 3] + units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }

    // MARK: Keys

    /// The modifier bits held (bit 2: left Alt) and up to six keys (HID usage codes); answered at once when Windows
    /// waits for a report, otherwise with the next transfer. The returned bytes go to the connection.
    package func set(modifiers: UInt8, keys: [UInt8] = []) -> [[UInt8]] {
        let report = [modifiers, 0] + keys.prefix(6) + [UInt8](repeating: 0, count: 6 - min(6, keys.count))
        lock.lock(); defer { lock.unlock() }
        reports.append(report)
        return flush()
    }
    private func flush() -> [[UInt8]] {
        var out: [[UInt8]] = []
        while !waiting.isEmpty, !reports.isEmpty {
            out.append(submitted(waiting.removeFirst(), status: 0, data: reports.removeFirst()))
        }
        return out
    }
    /// The reports that press `keys` as a hand does, modifiers first, or let them go in the other order (HID usages).
    package static func reports(_ usages: [Int], down: Bool) -> [(modifiers: UInt8, keys: [UInt8])] {
        let held = usages.filter { (0xE0...0xE7).contains($0) }.reduce(UInt8(0)) { bits, usage in bits | UInt8(1) << UInt8(usage - 0xE0) }
        let pressed: [UInt8] = usages.filter { (1...0x65).contains($0) }.map { UInt8($0) }
        var steps: [(modifiers: UInt8, keys: [UInt8])] = []
        if held != 0 || pressed.isEmpty { steps.append((modifiers: held, keys: [])) }
        if !pressed.isEmpty { steps.append((modifiers: held, keys: pressed)) }
        if down { return steps }
        steps.removeLast()
        return steps.reversed() + [(modifiers: 0, keys: [])]
    }
    /// Whether Windows has started reading the keyboard.
    package var ready: Bool { lock.lock(); defer { lock.unlock() }; return configured }

    // MARK: The protocol

    package func answer(code: UInt16, body: [UInt8]) -> (reply: [UInt8], imported: Bool) {
        if code == 0x8005 { return (op(0x0005, status: 0) + k32(1) + Self.record(interfaces: true), false) }
        let asked = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
        guard asked == Self.busID else { return (op(0x0003, status: 1), false) }
        return (op(0x0003, status: 0) + Self.record(interfaces: false), true)
    }
    private func op(_ code: UInt16, status: UInt32) -> [UInt8] { k16(0x0111) + k16(code) + k32(status) }
    private static func record(interfaces: Bool) -> [UInt8] {
        var path = [UInt8]("/ds-control/voice-key".utf8); path += [UInt8](repeating: 0, count: 256 - path.count)
        var bus = [UInt8](busID.utf8); bus += [UInt8](repeating: 0, count: 32 - bus.count)
        var record = path + bus + k32(1) + k32(1) + k32(2)
        record += [device[9], device[8], device[11], device[10], device[13], device[12]]
        record += [0, 0, 0, 1, 1, 1]
        if interfaces { record += [3, 1, 1, 0] }
        return record
    }

    /// A command whose transfer is answered now; nil while an interrupt transfer waits for a report. The replies
    /// that became due with it come in `due`.
    package func handle(_ header: [UInt8], _ rest: [UInt8]) -> [[UInt8]] {
        let command = kbe32(header, 0), seqnum = kbe32(header, 4)
        lock.lock(); defer { lock.unlock() }
        if command == 2 {
            let target = kbe32(header, 20)
            let found = waiting.firstIndex(of: target)
            if let found { waiting.remove(at: found) }
            return [basic(4, seqnum) + ki32(found == nil ? 0 : -104) + [UInt8](repeating: 0, count: 24)]
        }
        let endpoint = kbe32(header, 16), length = Int(Int32(bitPattern: kbe32(header, 24)))
        if endpoint == 0 {
            guard let back = control(Array(header[40..<48])) else { return [submitted(seqnum, status: -32, data: [])] }
            return [submitted(seqnum, status: 0, data: Array(back.prefix(length)))]
        }
        guard endpoint == 1, kbe32(header, 12) == 1 else { return [submitted(seqnum, status: -32, data: [])] }
        waiting.append(seqnum)
        return flush()
    }

    /// The connection ended.
    package func ended() { lock.lock(); waiting = []; reports = []; configured = false; lock.unlock() }

    private func control(_ setup: [UInt8]) -> [UInt8]? {
        let type = setup[0], request = setup[1], value = UInt16(setup[2]) | UInt16(setup[3]) << 8
        switch (type, request) {
        case (0x80, 6):
            switch value >> 8 {
            case 1: return Self.device
            case 2: return Self.configuration
            case 3: return Self.string(UInt8(value & 0xFF))
            default: return nil
            }
        case (0x81, 6):
            switch value >> 8 {
            case 0x21: return Self.hid
            case 0x22: return Self.report
            default: return nil
            }
        case (0x80, 0), (0x81, 0), (0x82, 0): return [0, 0]
        case (0x80, 8): return [1]
        case (0x00, 9): configured = true; return []
        case (0x21, 0x0A), (0x21, 0x0B), (0x21, 0x09): return []         // SET_IDLE, SET_PROTOCOL, SET_REPORT (the lights)
        case (0xA1, 0x01): return [UInt8](repeating: 0, count: 8)          // GET_REPORT
        case (0xA1, 0x02): return [0]                                       // GET_IDLE
        case (0xA1, 0x03): return [1]                                       // GET_PROTOCOL: report
        case (0x01, 11): return []
        case (0x02, 1), (0x00, 1), (0x00, 3), (0x02, 3): return []          // CLEAR_FEATURE, SET_FEATURE
        default: return nil
        }
    }
    private func submitted(_ seqnum: UInt32, status: Int32, data: [UInt8]) -> [UInt8] {
        basic(3, seqnum) + ki32(status) + ki32(Int32(data.count)) + ki32(0) + ki32(-1) + ki32(0) + [UInt8](repeating: 0, count: 8) + data
    }
    private func basic(_ command: UInt32, _ seqnum: UInt32) -> [UInt8] { k32(command) + k32(seqnum) + k32(0) + k32(0) + k32(0) }
}

private func kbe32(_ b: [UInt8], _ at: Int) -> UInt32 { b[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
private func k16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
private func k32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
private func ki32(_ v: Int32) -> [UInt8] { k32(UInt32(bitPattern: v)) }
