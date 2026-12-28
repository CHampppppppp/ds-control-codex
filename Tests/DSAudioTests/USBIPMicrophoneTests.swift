import DSBase
import XCTest
@testable import DSAudio

/// XP-302, D4: the controller's microphone as a USB device over USB/IP, as usbip-win2 asks for it. The bytes are the
/// protocol's (Linux's usbip_protocol.rst, 1.1.1), big-endian; the descriptors are USB Audio Class 1's.
final class USBIPMicrophoneTests: XCTestCase {
    private func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    private func read32(_ b: [UInt8], _ at: Int) -> UInt32 { b[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
    private func submit(_ seqnum: UInt32, in: Bool = true, ep: UInt32 = 0, length: Int, packets: Int = 0, setup: [UInt8] = [UInt8](repeating: 0, count: 8)) -> [UInt8] {
        be(1) + be(seqnum) + be(0x10001) + be(`in` ? 1 : 0) + be(ep) + be(0) + be(UInt32(length)) + be(0)
            + be(UInt32(bitPattern: Int32(packets == 0 ? -1 : packets))) + be(0) + setup
    }
    private func setup(_ type: UInt8, _ request: UInt8, value: UInt16 = 0, index: UInt16 = 0, length: UInt16) -> [UInt8] {
        [type, request, UInt8(value & 0xFF), UInt8(value >> 8), UInt8(index & 0xFF), UInt8(index >> 8), UInt8(length & 0xFF), UInt8(length >> 8)]
    }

    func testItIsListedAndImportedAsOneMicrophone() throws {
        let mic = USBIPMicrophone()
        XCTAssertEqual(USBIPMicrophone.opening([0x01, 0x11, 0x80, 0x05, 0, 0, 0, 0])?.code, 0x8005)
        XCTAssertNil(USBIPMicrophone.opening([0x01, 0x06, 0x80, 0x05, 0, 0, 0, 0]), "another version")
        let list = mic.answer(code: 0x8005, body: [])
        XCTAssertEqual(list.reply.count, 8 + 4 + 312 + 8, "one device with two interfaces")
        XCTAssertEqual(Array(list.reply[0..<4]), [0x01, 0x11, 0x00, 0x05])
        XCTAssertEqual(Array(list.reply[8 + 4 + 256..<8 + 4 + 259]), Array("1-1".utf8))
        XCTAssertEqual(Array(list.reply[8 + 4 + 300..<8 + 4 + 304]), [0x12, 0x09, 0x00, 0x01], "VID and PID")
        XCTAssertFalse(list.imported)
        let other = mic.answer(code: 0x8003, body: Array("2-1".utf8) + [UInt8](repeating: 0, count: 29))
        XCTAssertFalse(other.imported); XCTAssertEqual(read32(other.reply, 4), 1)
        let imported = mic.answer(code: 0x8003, body: Array("1-1".utf8) + [UInt8](repeating: 0, count: 29))
        XCTAssertTrue(imported.imported); XCTAssertEqual(imported.reply.count, 8 + 312)
    }

    /// Every serial that was ever given out, with what Windows was told under it: the descriptors and the volume's range. Windows may
    /// keep an endpoint's range by its serial: an old serial with other descriptors went on with the old +30 dB (seen on 2026-12-28,
    /// though not every time), and Doubao understood nothing.
    func testAChangedDeviceHasANewSerial() {
        let given = ["DSC-MIC": "c1f3e57ecf0ab8466cea71c89e3826516125619aee1dca5e1c4357d0cb790dd8",
                     "DSC-MIC2": "fb4a0b163c156c09d4abd7aa77117fd0871c2fa7c00908f716d04de43c039541"]
        let own = USBIPMicrophone.Identity.own
        let range = [USBIPMicrophone.quietest, USBIPMicrophone.loudest, USBIPMicrophone.volumeStep].flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        XCTAssertEqual(given[own.serial], SHA256.hex(USBIPMicrophone.device + USBIPMicrophone.configuration + range), """
            What Windows is told about the microphone changed, and it may go on with the old under this serial. Give Identity.own a new one and
            ADD a line for it here; never change a line. A new serial is a new microphone to Windows: every user has to choose it again
            in Doubao, so do it only when it must be, and say so in the release notes.
            """)
        XCTAssertEqual(own.name, "DualSense Microphone (DS Control)", "programs, the microphone lock and the users know it by this name")
        let mic = USBIPMicrophone()
        func text(_ index: UInt16) -> [UInt8]? { mic.handle(submit(1, length: 255, setup: setup(0x80, 6, value: 0x0300 | index, length: 255)), [], now: 0).map { Array($0[48...]) } }
        XCTAssertEqual(text(2), USBIPMicrophone.string(2)); XCTAssertEqual(text(3), USBIPMicrophone.string(3), "the app's own is what Windows gets")
        XCTAssertEqual(USBIPMicrophone.string(3)?.dropFirst(2).filter { $0 != 0 }, Array(own.serial.utf8))
    }

    func testTheDescriptorsSayAMonoMicrophoneAt48kHz() {
        let config = USBIPMicrophone.configuration
        XCTAssertEqual(Int(config[2]) | Int(config[3]) << 8, config.count, "wTotalLength")
        var at = 0, kinds: [UInt8] = []
        while at < config.count { kinds.append(config[at + 1]); at += Int(config[at]) }
        XCTAssertEqual(at, config.count, "every descriptor's length adds up")
        XCTAssertEqual(kinds, [2, 4, 0x24, 0x24, 0x24, 0x24, 4, 4, 0x24, 0x24, 5, 0x25])
        XCTAssertEqual(Int(config[9 + 9 + 5]), 9 + 12 + 9 + 9, "the audio control part's own length")
        XCTAssertNotNil(config.firstRange(of: [0x80, 0xBB, 0x00]), "48000 Hz")
        XCTAssertEqual(USBIPMicrophone.string(2)?.first, UInt8(2 + USBIPMicrophone.name.utf16.count * 2))
    }

    /// Windows' slider at 100 % is the sound as it came: the device's volume has nothing above 0 dB to give.
    func testItsVolumeCannotMakeTheSoundLouder() throws {
        let mic = listening()
        func ask(_ request: UInt8, _ selector: UInt16, length: Int) throws -> [UInt8] {
            Array(try XCTUnwrap(mic.handle(submit(1, length: length, setup: setup(0xA1, request, value: selector << 8 | 1, index: 0x0300, length: UInt16(length))), [], now: 0))[48...])
        }
        func set(_ selector: UInt16, _ data: [UInt8]) {
            _ = mic.handle(submit(2, in: false, length: data.count, setup: setup(0x21, 1, value: selector << 8 | 1, index: 0x0300, length: UInt16(data.count))), data, now: 0)
        }
        var clock = 0.0
        func hears() -> [Int16] {
            [Int16](repeating: 20_000, count: 1920).withUnsafeBufferPointer { mic.write($0) }
            clock += 1
            return play(mic, milliseconds: 40, from: clock)
        }
        XCTAssertEqual(try ask(0x83, 2, length: 2), [0, 0], "0 dB at most"); XCTAssertEqual(try ask(0x82, 2, length: 2), [0, 0xF4], "-12 dB")
        XCTAssertEqual(try ask(0x84, 2, length: 2), [0, 1]); XCTAssertEqual(try ask(0x81, 2, length: 2), [0, 0])
        XCTAssertEqual(hears(), [Int16](repeating: 20_000, count: 1920))
        set(2, [0, 30])                                                    // +30 dB
        XCTAssertEqual(try ask(0x81, 2, length: 2), [0, 0]); XCTAssertEqual(hears(), [Int16](repeating: 20_000, count: 1920))
        set(2, [0, 0xFA])                                                  // -6 dB
        XCTAssertEqual(Double(hears()[0]), 20_000 * 0.501, accuracy: 20)
        set(1, [1])
        XCTAssertEqual(try ask(0x81, 1, length: 1), [1]); XCTAssertEqual(hears(), [Int16](repeating: 0, count: 1920))
        set(1, [0]); set(2, [0, 0])
        XCTAssertEqual(hears()[0], 20_000)
    }

    func testControlRequestsAreAnsweredAndStreamingFollowsTheAlternateSetting() throws {
        let mic = USBIPMicrophone()
        var said: [Bool] = []
        mic.streaming = { said.append($0) }
        let device = try XCTUnwrap(mic.handle(submit(1, length: 18, setup: setup(0x80, 6, value: 0x0100, length: 18)), [], now: 0))
        XCTAssertEqual(read32(device, 0), 3); XCTAssertEqual(read32(device, 4), 1)
        XCTAssertEqual(read32(device, 20), 0, "status"); XCTAssertEqual(read32(device, 24), 18)
        XCTAssertEqual(Array(device[48...]), USBIPMicrophone.device)
        let short = try XCTUnwrap(mic.handle(submit(2, length: 9, setup: setup(0x80, 6, value: 0x0200, length: 9)), [], now: 0))
        XCTAssertEqual(short.count, 48 + 9, "no more than asked")
        let stall = try XCTUnwrap(mic.handle(submit(3, length: 0, setup: setup(0x80, 6, value: 0x0600, length: 10)), [], now: 0))
        XCTAssertEqual(Int32(bitPattern: read32(stall, 20)), -32, "what it has not is a stall")
        _ = mic.handle(submit(4, in: false, length: 0, setup: setup(0x01, 11, value: 1, index: 1, length: 0)), [], now: 0)
        _ = mic.handle(submit(5, in: false, length: 0, setup: setup(0x01, 11, value: 0, index: 1, length: 0)), [], now: 0)
        XCTAssertEqual(said, [true, false])
        mic.ended()
        XCTAssertEqual(said, [true, false], "not listening: nothing more to say")
    }

    func testSoundGoesOutInTimeAndSilenceFillsWhatHasNotCome() throws {
        let mic = USBIPMicrophone()
        _ = mic.handle(submit(1, in: false, length: 0, setup: setup(0x01, 11, value: 1, index: 1, length: 0)), [], now: 0)
        let samples = (0..<72).map { Int16($0 + 1) }
        samples.withUnsafeBufferPointer { mic.write($0) }
        // Less than a cushion waits for as long as a cushion lasts, then goes out all the same.
        XCTAssertTrue(play(mic, milliseconds: 40, from: 0).allSatisfy { $0 == 0 })
        let descriptors = (0..<2).flatMap { be(UInt32($0 * 96)) + be(96) + be(0) + be(0) }
        XCTAssertNil(mic.handle(submit(7, ep: 1, length: 192, packets: 2), descriptors, now: 10), "it waits for its sound")
        XCTAssertNil(mic.handle(submit(8, ep: 1, length: 192, packets: 2), descriptors, now: 10))
        XCTAssertEqual(try XCTUnwrap(mic.nextDue), 10.002, accuracy: 1e-9)
        XCTAssertEqual(mic.complete(now: 10.001), [])
        let first = mic.complete(now: 10.002)
        XCTAssertEqual(first.count, 1)
        let reply = first[0]
        XCTAssertEqual(read32(reply, 4), 7); XCTAssertEqual(read32(reply, 24), 192); XCTAssertEqual(read32(reply, 32), 2)
        XCTAssertEqual(reply.count, 48 + 192 + 32)
        XCTAssertEqual(Array(reply[48..<52]), [1, 0, 2, 0], "little-endian samples")
        XCTAssertEqual(Array(reply[48 + 144..<48 + 192]), [UInt8](repeating: 0, count: 48), "what has not come is silence")
        XCTAssertEqual(read32(reply, 48 + 192 + 16), 96, "the second packet starts at 96")
        // Unlinked before it was due: answered as unlinked, and never completed.
        let unlink = be(2) + be(9) + be(0x10001) + be(0) + be(1) + be(8) + [UInt8](repeating: 0, count: 24)
        XCTAssertEqual(USBIPMicrophone.following(unlink), 0)
        let unlinked = try XCTUnwrap(mic.handle(unlink, [], now: 10.003))
        XCTAssertEqual(read32(unlinked, 0), 4); XCTAssertEqual(Int32(bitPattern: read32(unlinked, 20)), -104)
        XCTAssertEqual(mic.complete(now: 11), [])
    }

    /// What the host hears in the next `milliseconds`, one transfer for each.
    private func play(_ mic: USBIPMicrophone, milliseconds: Int, from start: Double) -> [Int16] {
        (0..<milliseconds).flatMap { step -> [Int16] in
            let now = start + Double(step) / 1000
            _ = mic.handle(submit(100, ep: 1, length: 96, packets: 1), be(0) + be(96) + be(0) + be(0), now: now)
            return mic.complete(now: now + 0.0011).flatMap { reply in
                stride(from: 48, to: 48 + 96, by: 2).map { Int16(bitPattern: UInt16(reply[$0]) | UInt16(reply[$0 + 1]) << 8) }
            }
        }
    }
    private func listening() -> USBIPMicrophone {
        let mic = USBIPMicrophone()
        _ = mic.handle(submit(1, in: false, length: 0, setup: setup(0x01, 11, value: 1, index: 1, length: 0)), [], now: 0)
        return mic
    }

    func testItKeepsNoMoreThanThreeTenthsOfASecond() {
        let mic = listening()
        [Int16](repeating: 7, count: 48_000).withUnsafeBufferPointer { mic.write($0) }
        XCTAssertEqual(play(mic, milliseconds: 1000, from: 0).filter { $0 != 0 }.count, USBIPMicrophone.most)
    }

    /// The controller of the other computer: 10 ms of sound at a time, which the network hands over in bursts. A sound that
    /// goes out as it comes is full of holes (that was the noise); the cushion grows until the bursts fit into it.
    func testSoundThatComesInBurstsHasNoHolesOnceTheCushionFits() {
        let mic = listening(), frame = [Int16](repeating: 7, count: 480)
        var heard: [Int16] = []
        for step in 0..<400 {                                              // 4 s; every 100 ms ten frames at once
            if step % 10 == 9 { for _ in 0..<10 { frame.withUnsafeBufferPointer { mic.write($0) } } }
            heard += play(mic, milliseconds: 10, from: Double(step) / 100)
        }
        XCTAssertEqual(heard.suffix(3 * 48_000).filter { $0 == 0 }.count, 0, "three seconds without a hole")
        XCTAssertGreaterThan(heard.filter { $0 != 0 }.count, 3 * 48_000)
    }

    /// Hop over a Wi-Fi: every report up to 130 ms late, as measured between the maintainer's computers.
    func testTheOtherComputersSoundHasNoHolesFromTheFirstWord() {
        func holes(away: Bool) -> (holes: Int, behind: Double) {
            let mic = listening(), frame = [Int16](repeating: 7, count: 480)
            mic.comesFromAway(away)
            var sent = 0
            for step in 0..<400 {
                let late = [0, 2, 1, 4, 0, 13, 3, 0][step / 40 % 8]          // tens of ms; what waits comes at once, in order
                while sent <= step - late { frame.withUnsafeBufferPointer { mic.write($0) }; sent += 1 }
                _ = play(mic, milliseconds: 10, from: Double(step) / 100)
            }
            return (mic.holes, mic.behind)
        }
        XCTAssertGreaterThan(holes(away: false).holes, 0)
        XCTAssertEqual(holes(away: true).holes, 0)
        XCTAssertGreaterThanOrEqual(holes(away: true).behind, 0.24, "the voice key waits for as long")
    }

    /// Up to a second late, more than any cushion: waited for, so every sample comes out, in order, with nothing between. Later than
    /// that is a broken line, and silence.
    func testLateSoundOfTheOtherComputerIsWaitedForAndNoSilenceComesBetween() {
        /// Three seconds of sound, of which `late` tens of ms from the first second on come all at once afterwards.
        func hear(late: Int) -> (heard: [Int16], mic: USBIPMicrophone) {
            let mic = listening()
            mic.comesFromAway(true)
            var heard: [Int16] = [], sent = 0
            func send() { let frame = (0..<480).map { Int16((sent * 480 + $0) % 30_000 + 1) }; frame.withUnsafeBufferPointer { mic.write($0) }; sent += 1 }
            for id in 0..<20 { _ = mic.handle(submit(UInt32(id + 10), ep: 1, length: 960, packets: 10), transfer(10), now: 0) }
            var id = UInt32(100)
            for ms in 0..<4500 {
                let step = ms / 10, now = Double(ms) / 1000
                if ms % 10 == 0, step < 300, !(100..<100 + late).contains(step) { while sent <= step { send() } }
                for reply in mic.complete(now: now) {
                    heard += stride(from: 48, to: 48 + 960, by: 2).map { Int16(bitPattern: UInt16(reply[$0]) | UInt16(reply[$0 + 1]) << 8) }
                    _ = mic.handle(submit(id, ep: 1, length: 960, packets: 10), transfer(10), now: now); id += 1
                }
            }
            return (Array(heard.drop { $0 == 0 }), mic)
        }
        for late in [67, 100] {
            let (heard, mic) = hear(late: late)
            XCTAssertTrue(heard.prefix(300 * 480).elementsEqual((0..<300 * 480).map { Int16($0 % 30_000 + 1) }), "\(late)0 ms late")
            XCTAssertEqual(mic.holes, 0)
            XCTAssertGreaterThan(mic.longestLate, Double(late) / 100 - 0.42, "told to the log"); XCTAssertLessThan(mic.longestLate, Double(late) / 100)
        }
        let broken = hear(late: 140)
        XCTAssertEqual(broken.mic.holes, 1); XCTAssertTrue(broken.heard.prefix(300 * 480).contains(0))
    }
    /// The microphone closed: a program that goes on listening hears silence after the patience, and is not kept waiting for ever.
    func testAfterTheSoundIsOverAProgramHearsSilence() {
        let mic = listening()
        mic.comesFromAway(true)
        [Int16](repeating: 7, count: USBIPMicrophone.cushionAway).withUnsafeBufferPointer { mic.write($0) }
        _ = play(mic, milliseconds: 240, from: 0)
        _ = mic.handle(submit(100, ep: 1, length: 96, packets: 1), transfer(1), now: 1)
        XCTAssertEqual(mic.complete(now: 1.1), [], "it may still come")
        XCTAssertEqual(mic.complete(now: 1.1 + USBIPMicrophone.patience).count, 1)
        XCTAssertEqual(mic.longestLate, 0, "an end is not late")
        _ = play(mic, milliseconds: 700, from: 3)
        [Int16](repeating: 7, count: 480).withUnsafeBufferPointer { mic.write($0) }
        XCTAssertEqual(mic.longestLate, USBIPMicrophone.patience + 0.7, accuracy: 0.01, "longer than half a second is told too")
    }
    private func transfer(_ packets: Int) -> [UInt8] { (0..<packets).flatMap { be(UInt32($0 * 96)) + be(96) + be(0) + be(0) } }

    func testASoundAfterASilenceStartsWithTheSmallCushionAgain() {
        let mic = listening(), frame = [Int16](repeating: 7, count: 480)
        for round in 0..<3 {                                               // a sound with holes, then nothing for a second
            for _ in 0..<20 { frame.withUnsafeBufferPointer { mic.write($0) } }
            _ = play(mic, milliseconds: 300, from: Double(round) * 0.3)    // the clock goes on, or nothing is due
        }
        XCTAssertEqual(mic.holes, 2, "told to the log")
        _ = play(mic, milliseconds: 1000, from: 1)
        for _ in 0..<4 { frame.withUnsafeBufferPointer { mic.write($0) } } // 40 ms
        XCTAssertEqual(play(mic, milliseconds: 40, from: 2), [Int16](repeating: 7, count: 1920))
    }
}

/// When Windows has the microphone (`USBIPFollow`), a tick every two seconds.
final class USBIPFollowTests: XCTestCase {
    /// Ticks until it asks for something, at most `most`.
    private func ticks(_ follow: inout USBIPFollow, controller: Bool = true, serve: () -> Bool = { true }, most: Int = 40) -> (Int, USBIPFollow.Step)? {
        for n in 1...most { if let step = follow.tick(controller: controller, serve: serve) { return (n, step) } }
        return nil
    }

    func testItIsAttachedOnceWhileAControllerIsHere() {
        var follow = USBIPFollow(), served = 0
        XCTAssertNil(ticks(&follow, controller: false, serve: { served += 1; return true }), "no controller, no microphone")
        XCTAssertEqual(served, 0)
        XCTAssertTrue(ticks(&follow, serve: { served += 1; return true })! == (1, .attach))
        follow.ended(0, connected: true)
        XCTAssertNil(ticks(&follow, serve: { served += 1; return true }))
        XCTAssertEqual(served, 1)
    }
    func testWhatFailedIsTriedAgainAfterAboutTenSeconds() {
        var follow = USBIPFollow(), asked = 0
        XCTAssertTrue(ticks(&follow, serve: { asked += 1; return asked > 1 })! == (7, .attach), "the port was taken")
        XCTAssertEqual(asked, 2)
        follow.ended(1, connected: false)
        XCTAssertTrue(ticks(&follow, serve: { XCTFail("the port is open"); return false })! == (6, .attach), "the attach failed")
        follow.ended(1, connected: true)
        XCTAssertNil(ticks(&follow), "the driver has it already: a second attach would only fail again")
    }
    func testItGoesHalfAMinuteAfterTheControllerAndComesBackWithIt() {
        var follow = USBIPFollow()
        XCTAssertNotNil(ticks(&follow))
        XCTAssertNil(ticks(&follow, controller: false, most: 14), "changing from one link to the other")
        XCTAssertNil(ticks(&follow, most: 1))
        XCTAssertTrue(ticks(&follow, controller: false)! == (15, .detach))
        XCTAssertNil(ticks(&follow, controller: false))
        XCTAssertTrue(ticks(&follow)! == (1, .attach))
    }
}

/// How the voice keys and the USB microphone are put together in WindowsDesk.swift, which no test can run: it needs Doubao, the driver
/// and a controller on the other computer. So its source is read, on both systems, as OneAppTests does. When the code is written
/// another way on purpose, change the line here, and check on real Windows (docs/RELEASING.md).
final class USBIPMicrophoneWiringTests: XCTestCase {
    private func desk() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/WindowsDesk/WindowsDesk.swift"), encoding: .utf8)
            .split(whereSeparator: \.isNewline).filter { !$0.drop { $0 == " " }.hasPrefix("//") }.joined(separator: "\n")
    }
    /// The code from `start` to `end`, which has every one of `steps`, in this order.
    private func expect(_ steps: [String], from start: String, to end: String, _ why: String, line: UInt = #line) throws {
        let text = try desk()
        let from = try XCTUnwrap(text.range(of: start), "WindowsDesk.swift has no `\(start)`", line: line)
        let to = try XCTUnwrap(text.range(of: end, range: from.upperBound..<text.endIndex), "WindowsDesk.swift has no `\(end)`", line: line)
        var rest = text[from.upperBound..<to.lowerBound]
        for step in steps {
            guard let found = rest.range(of: step) else { return XCTFail("`\(step)` is gone or comes too late: \(why)", line: line) }
            rest = rest[found.upperBound...]
        }
    }
    private let hold = "let hold: (Bool) throws -> Void = {", toggle = "let toggle: (Bool) throws -> Void = {"
    private let away = "usb?.away(hid.transport == .remote)"

    func testTheMicrophoneKnowsOfHopBeforeTheVoiceKeyGoesDown() throws {
        let why = "over Hop the dictation starts with the small cushion, so words are cut by silence and recognised wrongly"
        try expect([away, "older.start(", "voiceOutput.send(true)"], from: hold, to: "let voiceLevel", why)
        try expect([away, "let tap = {", "return tap()"], from: toggle, to: "let older", why)
    }
    func testTheLastWordsAreWaitedForOverHopOnly() throws {
        try expect(["let tail: () -> Int = { hid.transport == .remote ? Int((usb?.behind ?? 0) * 1000) + 60 : 0 }"], from: "let usb =", to: "let voiceOutput",
                   "over Hop the last words are lost, or without Hop every dictation ends late")
        try expect(["tail: tail,"], from: "voice: .init(", to: "options:", "held dictation over Hop loses its last words")
        try expect(["min(1500, tail())", "guard wait > 0 else { return tap() }", "ending = (engine.schedule(after: Double(wait) / 1000) { finish(false) }, tap)"],
                   from: toggle, to: "let older", "a dictation that is switched off over Hop loses its last words")
    }
    func testAPressWhileTheLastWordsAreOnTheirWayStartsTheNextDictation() throws {
        try expect(["let ended = ending != nil", "finish(false)", away, "&& !ended"], from: toggle, to: "let older", "a press right after the end is lost, or ends the dictation it should start")
        try expect(["finish(true)", "voiceOutput.send(true)"], from: hold, to: "let voiceLevel", "holding right after a switched dictation mixes the two keys")
    }
    func testTheControllersSoundGoesToTheMicrophoneAndTheMicrophoneToWindows() throws {
        let why = "programs hear nothing of the controller, or another sound than it sent"
        try expect(["ControllerMicrophone.shared.listen { usb.write($0) }", "engine.schedule(after: 1, repeating: 2)", "follow.tick(controller: hid.transport != nil, serve: { usb.start() })",
                    "case .attach: usb.attach {", "follow.ended(status, connected: connected)", "case .detach: usb.detach()"], from: "if let usb {", to: "voiceKeyboardReady", why)
    }
}

final class USBIPKeyboardTests: XCTestCase {
    func testAChordGoesDownModifiersFirstAndComesUpLast() {
        func shape(_ usages: [Int], _ down: Bool) -> [[UInt8]] { USBIPKeyboard.reports(usages, down: down).map { [$0.modifiers] + $0.keys } }
        XCTAssertEqual(shape([0xE2, 0x2C], true), [[4], [4, 0x2C]], "Alt+Space")
        XCTAssertEqual(shape([0xE2, 0x2C], false), [[4], [0]])
        XCTAssertEqual(shape([0xE2], true) + shape([0xE2], false), [[4], [0]], "left Alt held")
        XCTAssertEqual(shape([0x3A], true) + shape([0x3A], false), [[0, 0x3A], [0]], "F1")
    }
}
