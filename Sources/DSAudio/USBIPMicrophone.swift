// XP-302, D4 (2026-12-22): the Bluetooth controller's microphone as a USB microphone every program on Windows can
// use. DS Control serves one USB device over USB/IP on this computer only (127.0.0.1); usbip-win2, a signed USB/IP
// client, attaches it, and Windows sees an ordinary USB Audio Class 1 microphone: 48 kHz, mono, 16-bit, one
// isochronous IN endpoint. The sound is what BluetoothCapture decodes from the controller.
//
// This file is the device and the protocol only (Linux's Documentation/usb/usbip_protocol.rst, version 1.1.1), with
// no sockets and no clock of its own, so that it can be tested whole. The system's side (the socket, the thread that
// completes transfers in time, attaching) is WindowsDesk's.
import Foundation

package final class USBIPMicrophone: @unchecked Sendable {
    package static let name = "DualSense Microphone (DS Control)"        // l10n: data (a USB device's name, as Windows lists it)
    package static let busID = "1-1", rate = 48_000
    /// One USB frame (1 ms) of sound: 48 samples of 2 bytes.
    package static let packet = rate / 1000 * 2
    /// The longest the sound may lag behind the controller before the oldest is dropped.
    package static let most = rate * 3 / 10, mostAway = rate * 2
    /// What is collected before the sound begins, and again after it ran dry (40 ms, as the Mac's plug-in). A sound that ran
    /// dry and went on comes in bigger bursts (the other computer's, over Wi-Fi): twice as much each time, up to 160 ms.
    package static let cushion = rate / 25, mostCushion = rate * 4 / 25
    /// The same while the controller is on the other computer (Hop): 240 ms, up to 480. A dictation program turns a hole into
    /// wrong words and does not mind the wait, and a Wi-Fi alone is late by more than 40 ms many times a minute.
    package static let cushionAway = rate * 6 / 25, mostCushionAway = rate * 12 / 25
    /// Sound from the other computer that is late is waited for this long, in seconds: the host's transfers stay open, and the
    /// program hears the same sound the note does, only later. Silence in its place cuts a word in two. After that it is over.
    package static let patience = 1.0

    /// Told when a program starts (true) or stops (false) listening: the capture opens and closes with it.
    package var streaming: (Bool) -> Void = { _ in }
    /// Every command, for finding out what a host asks (nil: nothing).
    package var trace: ((String) -> Void)?
    private let lock = NSLock()
    private var samples: [Int16] = [], start = 0
    /// `flowing`: sound goes out. Otherwise silence does, `silent` samples since it ran dry and `waited` since new sound came.
    private var away = false
    private var first: Int { away ? Self.cushionAway : Self.cushion }
    private var flowing = false, cushion = USBIPMicrophone.cushion, silent = Int.max, waited = 0
    private var listening = false, broken = 0
    /// The device has a volume of its own whose top is the sound as it is. Without one Windows puts its own there, and that
    /// goes to +30 dB: Doubao sets it to 100 % whenever it listens, and a voice is cut off at full scale (2026-12-28). The
    /// lowest is only -12 dB: a slider left in the middle must not make a voice too quiet. In 1/256 dB.
    package static let quietest: Int16 = -12 * 256, loudest: Int16 = 0, volumeStep: Int16 = 256
    private var volume = USBIPMicrophone.loudest, muted = false
    private var gain: Float { muted ? 0 : volume == Self.loudest ? 1 : pow(10, Float(volume) / 256 / 20) }
    /// How often the sound ran dry and went on within half a second, since a program began to listen.
    package var holes: Int { lock.lock(); defer { lock.unlock() }; return broken }
    private var latest = 0.0
    /// The longest the sound was late in its middle since a program began to listen, in seconds: waited for, or silence in
    /// its place. After three seconds it is another sound.
    package var longestLate: Double { lock.lock(); defer { lock.unlock() }; return latest }
    /// Isochronous transfers waiting for their sound, in order, with when each is due.
    private var waiting: [(seqnum: UInt32, packets: Int, lengths: [Int], due: Double)] = []
    private var lastDue = 0.0
    /// Since when the first transfer waits for late sound, and when to look again.
    private var late: (since: Double, look: Double)?

    private let identity: Identity
    package init(identity: Identity = .own) { self.identity = identity }

    // MARK: The sound

    /// The controller is on the other computer, so its sound comes over the network.
    package func comesFromAway(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard on != away else { return }
        away = on; cushion = first
    }
    /// How far behind the controller the sound is that a program hears now, in seconds.
    package var behind: Double { lock.lock(); defer { lock.unlock() }; return Double(max(cushion, samples.count - start)) / Double(Self.rate) }

    /// 48 kHz mono, from the capture's thread.
    package func write(_ block: UnsafeBufferPointer<Int16>) {
        lock.lock(); defer { lock.unlock() }
        guard listening else { return }
        if !flowing, samples.count == start, !block.isEmpty {
            // Half a second without sound is the microphone closed and opened again; less is a hole in one sound.
            if silent < Self.rate / 2 { cushion = min(cushion * 2, away ? Self.mostCushionAway : Self.mostCushion); broken += 1 } else { cushion = first }
            if silent < Self.rate * 2 { latest = max(latest, Double(silent) / Double(Self.rate) + (away ? Self.patience : 0)) }
            waited = 0
        }
        samples.append(contentsOf: block)
        let most = away ? Self.mostAway : Self.most
        if samples.count - start > most { start = samples.count - most }
        if start > 48_000 { samples.removeFirst(start); start = 0 }
    }
    /// `count` samples as little-endian bytes; silence for what has not come, and while a cushion is collected.
    private func take(_ count: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count * 2)
        let held = samples.count - start
        if !flowing {
            // `waited`: the end of a sound is shorter than the cushion and goes out all the same.
            if held > 0, held >= cushion || waited >= cushion { flowing = true }
            else {
                if held > 0 { waited += count }
                silent = min(silent, Self.rate * 3) + count
                return out
            }
        }
        let have = min(count, held)
        if have < count { flowing = false; silent = 0; waited = 0 }
        let gain = gain
        for i in 0..<have {
            let value = UInt16(bitPattern: gain == 1 ? samples[start + i] : Int16(Float(samples[start + i]) * gain))
            out[i * 2] = UInt8(value & 0xFF); out[i * 2 + 1] = UInt8(value >> 8)
        }
        start += have
        return out
    }

    // MARK: Descriptors

    /// Who the device says it is. Only the check on real Windows gives another one (docs/RELEASING.md): Windows keeps an endpoint's
    /// volume range and settings by it, and the check must not touch those of the user's microphone.
    package struct Identity {
        package let product: UInt8, name: String, serial: String
        /// Windows may keep an endpoint's volume range by the serial: "DSC-MIC" had none of its own, and up to +30 dB.
        package static let own = Identity(product: 1, name: USBIPMicrophone.name, serial: "DSC-MIC2")
        package init(product: UInt8, name: String, serial: String) { self.product = product; self.name = name; self.serial = serial }
    }
    package static let device: [UInt8] = [
        18, 1, 0x00, 0x02, 0, 0, 0, 64,
        0x09, 0x12, 0x01, 0x00,          // pid.codes test VID 0x1209, PID 0x0001: a device of this computer only
        0x01, 0x01, 1, 2, 3, 1,          // with a serial number: without one Windows takes every new connection for a new device
    ]
    package static let configuration: [UInt8] = {
        let body: [UInt8] = [
            9, 4, 0, 0, 0, 1, 1, 0, 0,                                  // interface 0: audio control
            9, 0x24, 1, 0x00, 0x01, 39, 0, 1, 1,                         // header: UAC 1.0, 39 bytes, streaming interface 1
            12, 0x24, 2, 1, 0x01, 0x02, 0, 1, 0x00, 0x00, 0, 0,          // input terminal 1: a microphone, one channel
            9, 0x24, 6, 3, 1, 1, 0x00, 0x03, 0,                          // feature unit 3, from 1: mute and volume of channel 1
            9, 0x24, 3, 2, 0x01, 0x01, 0, 3, 0,                          // output terminal 2: USB streaming, from 3
            9, 4, 1, 0, 0, 1, 2, 0, 0,                                   // interface 1, alternate 0: no sound
            9, 4, 1, 1, 1, 1, 2, 0, 0,                                   // interface 1, alternate 1: sound
            7, 0x24, 1, 2, 1, 0x01, 0x00,                                // general: from terminal 2, PCM
            11, 0x24, 2, 1, 1, 2, 16, 1, 0x80, 0xBB, 0x00,               // type I: mono, 16-bit, 48000 Hz
            9, 5, 0x81, 0x05, UInt8(packet & 0xFF), UInt8(packet >> 8), 1, 0, 0,   // endpoint 1 IN, isochronous, asynchronous
            7, 0x25, 1, 0x01, 0, 0, 0,                                   // the rate can be set
        ]
        let total = 9 + body.count
        return [9, 2, UInt8(total & 0xFF), UInt8(total >> 8), 2, 1, 0, 0x80, 50] + body
    }()
    private var device: [UInt8] { var bytes = Self.device; bytes[10] = identity.product; return bytes }
    package static func string(_ index: UInt8, of identity: Identity = .own) -> [UInt8]? {
        let text: String
        switch index {
        case 0: return [4, 3, 0x09, 0x04]                                // English (US)
        case 1: text = "DS Control"
        case 2: text = identity.name
        case 3: text = identity.serial
        default: return nil
        }
        let units = Array(text.utf16)
        return [UInt8(2 + units.count * 2), 3] + units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }

    // MARK: The protocol

    /// The connection's opening request (`OP_REQ_DEVLIST` or `OP_REQ_IMPORT`): its code, and how many more bytes it has.
    package static func opening(_ header: [UInt8]) -> (code: UInt16, more: Int)? {
        guard header.count == 8, be16(header, 0) == 0x0111 else { return nil }
        switch be16(header, 2) {
        case 0x8005: return (0x8005, 0)
        case 0x8003: return (0x8003, 32)
        default: return nil
        }
    }
    /// The answer to an opening request. After an import that succeeded the transfers begin.
    package func answer(code: UInt16, body: [UInt8]) -> (reply: [UInt8], imported: Bool) {
        if code == 0x8005 {
            return (op(0x0005, status: 0) + u32(1) + deviceRecord(interfaces: true), false)
        }
        let asked = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
        guard asked == Self.busID else { return (op(0x0003, status: 1), false) }
        return (op(0x0003, status: 0) + deviceRecord(interfaces: false), true)
    }
    private func op(_ code: UInt16, status: UInt32) -> [UInt8] { u16(0x0111) + u16(code) + u32(status) }
    private func deviceRecord(interfaces: Bool) -> [UInt8] {
        let device = device
        var path = [UInt8]("/ds-control/microphone".utf8); path += [UInt8](repeating: 0, count: 256 - path.count)
        var bus = [UInt8](Self.busID.utf8); bus += [UInt8](repeating: 0, count: 32 - bus.count)
        var record = path + bus + u32(1) + u32(1) + u32(2)               // bus 1, device 1, full speed
        record += [device[9], device[8], device[11], device[10], device[13], device[12]]   // VID, PID, bcdDevice, big-endian
        record += [0, 0, 0, 1, 1, 2]                                   // class per interface, configuration 1, one of them, two interfaces
        if interfaces { record += [1, 1, 0, 0, 1, 2, 0, 0] }           // audio control, audio streaming
        return record
    }

    /// One command after the import: its 48-byte header, then what follows it (`more` bytes, from `following`).
    package static func following(_ header: [UInt8]) -> Int? {
        guard header.count == 48 else { return nil }
        switch be32(header, 0) {
        case 1:
            let out = be32(header, 12) == 0, length = Int(Int32(bitPattern: be32(header, 24))), packets = Int(Int32(bitPattern: be32(header, 32)))
            guard length >= 0, length <= 1 << 20, packets >= -1, packets <= 1024 else { return nil }
            return (out ? length : 0) + max(0, packets) * 16
        case 2: return 0
        default: return nil
        }
    }

    /// A command, whole. Control transfers are answered now; an isochronous one waits for its sound (`due`).
    package func handle(_ header: [UInt8], _ rest: [UInt8], now: Double) -> [UInt8]? {
        let command = be32(header, 0), seqnum = be32(header, 4)
        if command == 2 {
            let target = be32(header, 20)
            lock.lock()
            let found = waiting.firstIndex { $0.seqnum == target }
            if let found { waiting.remove(at: found) }
            lock.unlock()
            return basic(4, seqnum) + i32(found == nil ? 0 : -104) + [UInt8](repeating: 0, count: 24)
        }
        let endpoint = be32(header, 16), length = Int(Int32(bitPattern: be32(header, 24)))
        let packets = Int(Int32(bitPattern: be32(header, 32)))
        if endpoint == 0 {
            let setup = Array(header[40..<48])
            let data = be32(header, 12) == 0 ? Array(rest.prefix(length)) : []
            let back = control(setup, data)
            trace?("control \(setup.map { String(format: "%02x", $0) }.joined(separator: " ")) \(back == nil ? "stall" : "ok")")
            guard let back else { return submitted(seqnum, status: -32, data: [], packets: -1) }
            return submitted(seqnum, status: 0, data: Array(back.prefix(length)), packets: -1)
        }
        guard endpoint == 1, be32(header, 12) == 1, packets > 0 else {
            trace?("submit ep \(endpoint) dir \(be32(header, 12)) packets \(packets) length \(length): stall")
            return submitted(seqnum, status: -32, data: [], packets: -1)
        }
        let lengths = (0..<packets).map { Int(be32(rest, $0 * 16 + 4)) }
        lock.lock(); defer { lock.unlock() }
        let begin = max(now, lastDue)
        lastDue = begin + Double(packets) / 1000
        waiting.append((seqnum, packets, lengths, lastDue))
        return nil
    }

    /// When the next waiting transfer is due; nil when none waits.
    package var nextDue: Double? { lock.lock(); defer { lock.unlock() }; return waiting.first.map { late?.look ?? $0.due } }

    /// Whether the first transfer waits for sound that is late. When it has come, the clock goes on from now.
    private func waitsForSound(now: Double) -> Bool {
        guard away, flowing, let first = waiting.first else { late = nil; return false }
        let needed = first.lengths.reduce(0) { $0 + min($1, Self.packet) / 2 }
        if samples.count - start < needed {
            let since = late?.since ?? now
            late = (since, now + 0.002)
            if now - since < Self.patience { return true }
        } else if let late {
            latest = max(latest, now - late.since)
            let behind = now - first.due
            for i in waiting.indices { waiting[i].due += behind }
            lastDue += behind
        }
        late = nil
        return false
    }

    /// Every transfer due by `now`, answered with the sound that came for it.
    package func complete(now: Double) -> [[UInt8]] {
        lock.lock(); defer { lock.unlock() }
        var replies: [[UInt8]] = []
        while let first = waiting.first, first.due <= now, !waitsForSound(now: now) {
            waiting.removeFirst()
            var data: [UInt8] = [], descriptors: [UInt8] = [], offset = 0
            for length in first.lengths {
                let actual = min(length, Self.packet)
                data += take(actual / 2)
                descriptors += u32(UInt32(offset)) + u32(UInt32(length)) + u32(UInt32(actual)) + u32(0)
                offset += length
            }
            replies.append(submitted(first.seqnum, status: 0, data: data, packets: first.packets) + descriptors)
        }
        return replies
    }

    /// The connection ended: the next one starts quiet.
    package func ended() {
        lock.lock(); waiting = []; lastDue = 0; late = nil; let was = listening; listening = false; lock.unlock()
        if was { streaming(false) }
    }

    private func control(_ setup: [UInt8], _ data: [UInt8]) -> [UInt8]? {
        let type = setup[0], request = setup[1], value = UInt16(setup[2]) | UInt16(setup[3]) << 8, index = UInt16(setup[4]) | UInt16(setup[5]) << 8
        switch (type, request) {
        case (0x80, 6):
            switch value >> 8 {
            case 1: return device
            case 2: return Self.configuration
            case 3: return Self.string(UInt8(value & 0xFF), of: identity)
            default: return nil
            }
        case (0x80, 0), (0x81, 0), (0x82, 0): return [0, 0]
        case (0x80, 8): return [1]
        case (0x00, 9): return []
        case (0x81, 10): return [index == 1 && listening ? 1 : 0]
        case (0x01, 11):
            guard index <= 1, value <= (index == 1 ? 1 : 0) else { return nil }
            if index == 1 { listen(value == 1) }
            return []
        case (0x21, 1), (0xA1, 0x81), (0xA1, 0x82), (0xA1, 0x83), (0xA1, 0x84): return feature(request, value: value, index: index, data)
        case (0x22, 1): return []                                         // SET_CUR of the rate: it is 48 kHz
        case (0xA2, 0x81), (0xA2, 0x82), (0xA2, 0x83): return [0x80, 0xBB, 0x00]
        case (0x01, 1), (0x02, 1): return []                              // CLEAR_FEATURE
        default: return nil
        }
    }
    /// The feature unit's mute (selector 1) and volume (2), of its one channel.
    private func feature(_ request: UInt8, value: UInt16, index: UInt16, _ data: [UInt8]) -> [UInt8]? {
        guard index == 0x0300, value & 0xFF == 1 else { return nil }
        lock.lock(); defer { lock.unlock() }
        func bytes(_ v: Int16) -> [UInt8] { [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
        switch (value >> 8, request) {
        case (1, 1): guard data.count == 1 else { return nil }; muted = data[0] != 0; return []
        case (1, 0x81): return [muted ? 1 : 0]
        case (2, 1):
            guard data.count == 2 else { return nil }
            volume = min(Self.loudest, max(Self.quietest, Int16(bitPattern: UInt16(data[0]) | UInt16(data[1]) << 8)))
            return []
        case (2, 0x81): return bytes(volume)
        case (2, 0x82): return bytes(Self.quietest)
        case (2, 0x83): return bytes(Self.loudest)
        case (2, 0x84): return bytes(Self.volumeStep)
        default: return nil
        }
    }
    private func listen(_ on: Bool) {
        lock.lock()
        let changed = listening != on
        listening = on; late = nil
        if on { samples = []; start = 0; flowing = false; silent = .max; waited = 0; cushion = first; broken = 0; latest = 0 } else { waiting = [] }
        lock.unlock()
        if changed { streaming(on) }
    }

    private func submitted(_ seqnum: UInt32, status: Int32, data: [UInt8], packets: Int) -> [UInt8] {
        basic(3, seqnum) + i32(status) + i32(Int32(data.count)) + i32(0) + i32(Int32(packets)) + i32(0) + [UInt8](repeating: 0, count: 8) + data
    }
    private func basic(_ command: UInt32, _ seqnum: UInt32) -> [UInt8] { u32(command) + u32(seqnum) + u32(0) + u32(0) + u32(0) }
}

/// When the microphone is attached and detached, asked every two seconds: while a controller is here Windows has it. An attach that
/// failed, or a port that was taken, is tried again ten seconds later.
package struct USBIPFollow {
    package enum Step { case attach, detach }
    private var serving = false, attached = false, rest = 0, gone = 0
    package init() {}

    /// `serve` opens the port, once; false when it is taken.
    package mutating func tick(controller: Bool, serve: () -> Bool) -> Step? {
        // Changing from one link to the other leaves a moment without a controller: half a minute is let pass.
        gone = controller ? 0 : gone + 1
        if gone == 0, !attached {
            guard rest == 0 else { rest -= 1; return nil }
            serving = serving || serve()
            guard serving else { rest = 5; return nil }
            attached = true
            return .attach
        } else if gone >= 15, attached { attached = false; return .detach }
        return nil
    }
    /// The attach ended with `status`. With the driver connected already (`connected`) there is nothing to try again.
    package mutating func ended(_ status: Int32, connected: Bool) {
        if status != 0, !connected { attached = false; rest = 5 }
    }
}

private func be16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) << 8 | UInt16(b[at + 1]) }
private func be32(_ b: [UInt8], _ at: Int) -> UInt32 { UInt32(be16(b, at)) << 16 | UInt32(be16(b, at + 2)) }
private func u16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
private func u32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
private func i32(_ v: Int32) -> [UInt8] { u32(UInt32(bitPattern: v)) }
