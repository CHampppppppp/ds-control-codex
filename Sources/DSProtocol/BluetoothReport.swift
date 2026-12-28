// The Bluetooth side of the DualSense byte protocol: report 0x31 in and out with its checksum, the audio packets
// (voice coils, speaker, microphone session) and the composer that shares one report stream between them.
// Moved from the App's ControllerTransport.swift (XP-107); the checksum is this module's own CRC-32, not zlib's.
import VoiceCoil

package enum BluetoothReport {
    package static let id: UInt8 = 0x31
    package static let length = 78
    private static let checksumOffset = length - 4

    /// The CRC-32 of the link's header byte (0xa1 for input, 0xa2 for output) and the packet without its last four.
    private static func checksum(_ packet: [UInt8], prefix: UInt8) -> UInt32 {
        CRC32.checksum(packet[..<(packet.count - 4)], continuing: CRC32.checksum([prefix]))
    }

    package static func validInput(_ packet: [UInt8]) -> Bool {
        guard packet.count == length, packet[0] == id else { return false }
        let expected = checksum(packet, prefix: 0xa1)
        return (0..<4).allSatisfy { packet[checksumOffset + $0] == UInt8(truncatingIfNeeded: expected >> ($0 * 8)) }
    }

    package static func output(_ report: [UInt8], sequence: UInt8) -> [UInt8]? {
        guard report.count == 63, report[0] == 2 else { return nil }
        var packet = [UInt8](repeating: 0, count: length)
        packet[0] = id; packet[1] = sequence << 4; packet[2] = 0x10
        packet.replaceSubrange(3..<65, with: report.dropFirst())
        seal(&packet)
        return packet
    }

    private static func seal(_ packet: inout [UInt8]) {
        let crc = checksum(packet, prefix: 0xa2), offset = packet.count - 4
        for index in 0..<4 { packet[offset + index] = UInt8(truncatingIfNeeded: crc >> (index * 8)) }
    }

    package static let coilInterval = 32.0 / 3000

    /// 48 kHz PCM for the coils as the Bluetooth sender carries it: interleaved int8 stereo at 3 kHz, each sample the
    /// mean of 16. BT-CLICK: every sample first passes `softClip`, the output stage of the USB mixer
    /// (`Mixer.process`), so both links are given the same signal; before, Bluetooth sent the buffer as it was and a
    /// strong cue was up to 2.4 dB louder there than over USB. The scroll click keeps 98.8 % of its energy through
    /// this channel (BluetoothCoilFidelityTests).
    package static func coilPCM(left: [Float], right: [Float]) -> [UInt8] {
        guard left.count == right.count, !left.isEmpty else { return [] }
        var pcm = [UInt8](); pcm.reserveCapacity(2 * ((left.count + 15) / 16))
        func sample(_ channel: ArraySlice<Float>) -> UInt8 {
            let average = channel.reduce(0) { $0 + softClip($1) } / 16
            return UInt8(bitPattern: Int8((min(1, max(-1, average)) * 127).rounded()))
        }
        for start in stride(from: 0, to: left.count, by: 16) {
            let range = start..<min(start + 16, left.count)
            pcm.append(sample(left[range])); pcm.append(sample(right[range]))
        }
        return pcm
    }

    package static func sealed(_ packet: [UInt8]) -> [UInt8] { var packet = packet; seal(&packet); return packet }

    // Microphone session (upstream dualsense-audio-macos, hardware-verified; design 4.2). Unsealed, sequence 0.
    /// Audio configuration, sent before the microphone opens: speaker volume and pre-gain at maximum. Only the
    /// audio valid bits (0xE0, 0x82) are set, so lights, triggers and the coils are left as they are.
    package static func audioConfiguration() -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: length)
        packet[0] = id; packet[2] = 0x10; packet[3] = 0xE0; packet[4] = 0x82
        packet[8] = 0x7F; packet[9] = 0x40; packet[10] = 0x31; packet[40] = 0x07
        return packet
    }
    /// Opens (0xFF) or closes (0xFE) the microphone; `counter` is the audio counter shared with the composer.
    package static func microphone(open: Bool, counter: UInt8) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: 142)
        packet[0] = 0x32; packet[2] = 0x91; packet[3] = 7; packet[4] = open ? 0xFF : 0xFE
        packet[9] = 48; packet[10] = counter; packet[11] = 0x92; packet[12] = 64
        return packet
    }
    /// An input report that carries a microphone frame: [1] bit 1 set, [2] frame counter, [3..<74] Opus.
    package static func isMicrophone(_ packet: [UInt8]) -> Bool { packet.count >= 74 && packet[0] == id && packet[1] & 0x02 != 0 }
}

/// Bluetooth audio streams packed into DS5Dongle sub-packets (design 4.3), one 0x31/78 report per tick at most.
/// Every stream shares one audio counter and the flags byte; while the microphone is open the flags carry bit 0, or
/// the controller closes it. Called once per `BluetoothReport.coilInterval`:
///   coil      [0x91,4,flags,48,d,n][0x92,64, 64 B coil]        every tick while the coils play, n += 1 (d: `coilDepth`)
///   speaker   [0x91,4,flags,48,d,n][0xD3,31, 2×31 B Opus]      every other free tick, n += 2
/// The coils go first: the speaker waits while they play and resumes where it stopped.
package struct BluetoothComposer {
    package static let speakerFrame = 31
    /// The second buffer byte of the audio control block is how much coil sound the controller collects before it
    /// starts to play: one report of 32 samples per 8 (accelerometer bench 2026-12-08, BluetoothClickHardwareTests).
    /// With the 48 this sender always wrote, nothing played until six reports (64 ms) were there, and what was left
    /// stayed in the controller until later reports pushed it out: a one-report scroll click was felt only every
    /// sixth click, six at once. Values that are not a multiple of 8 (0, 2, 4, 6, 12) played nothing at all.
    ///
    /// So a cue waits for exactly itself: a cue of n reports says 8 × n, up to the old 48. It starts when its last
    /// report arrives, plays without a gap whatever the link does, and leaves nothing behind. One report (the scroll
    /// click) plays as it arrives. A cue of six reports or more is as it was.
    package static func coilDepth(reports: Int) -> UInt8 { UInt8(8 * max(1, min(6, reports))) }
    package static let speakerDepth: UInt8 = 48
    /// Hardware bench only: both buffer bytes as given, whatever the cue.
    package static var probeDepths: (UInt8, UInt8)?
    private var depth = coilDepth(reports: 6)
    package private(set) var coil = ArraySlice<UInt8>()
    package var microphone = false
    package init() {}
    private var counter: UInt8 = 0, rest = false
    package var coiling: Bool { !coil.isEmpty }
    /// Whether this tick may carry the speaker: the coils go first, and a speaker report (two 10 ms Opus frames)
    /// leaves the next tick free, so the speaker runs at 21.33 ms and the link carries one report per tick.
    package var speakerTurn: Bool { coil.isEmpty && !rest }
    package var flags: UInt8 { 0x66 | (microphone ? 1 : 0) }

    package mutating func reset() { coil = []; microphone = false; counter = 0; rest = false; depth = Self.coilDepth(reports: 6) }
    /// The audio counter for a report sent outside the composer (the microphone toggle), which advances it by one.
    package mutating func takeCounter() -> UInt8 { defer { counter &+= 1 }; return counter }
    /// Interleaved int8 stereo at 3 kHz (`BluetoothReport.coilPCM`); replaces whatever is still playing.
    package mutating func play(coil pcm: [UInt8]) { coil = pcm[...]; depth = Self.coilDepth(reports: (pcm.count + 63) / 64) }
    package mutating func stopCoil() { coil = [] }

    private mutating func take(_ count: Int) -> [UInt8] {
        let chunk = Array(coil.prefix(count)); coil = coil.dropFirst(count)
        return chunk + [UInt8](repeating: 0, count: count - chunk.count)
    }

    /// This tick's report, without sequence or checksum (`HIDConnection` adds both), or nil for nothing to send.
    /// `speaker` is one report's two Opus frames, pulled only on a speaker turn. Coil and speaker never share a
    /// report (0x33): together they overrun the link and the voice stutters (BT-SPEAKER, hardware 2026-11-20).
    package mutating func next(speaker voice: [UInt8]?) -> [UInt8]? {
        if coiling { rest = false; return frame(step: 1, coil: depth, [0x92, 64] + take(64)) }
        guard speakerTurn else { rest = false; return nil }
        guard let voice, voice.count == 2 * Self.speakerFrame else { return nil }
        rest = true
        return frame(step: 2, coil: Self.coilDepth(reports: 6), [0xD3, UInt8(Self.speakerFrame)] + voice)
    }

    private mutating func frame(step: UInt8, coil: UInt8, _ blocks: [UInt8]) -> [UInt8] {
        defer { counter &+= step }
        var packet = [UInt8](repeating: 0, count: BluetoothReport.length)
        let depths = Self.probeDepths ?? (Self.speakerDepth, coil)
        let body = [BluetoothReport.id, 0, 0x91, 4, flags, depths.0, depths.1, counter] + blocks
        packet.replaceSubrange(0..<body.count, with: body)
        return packet
    }
}
