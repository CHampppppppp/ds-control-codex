import DSAudio
import DSBase
import Foundation
import PlatformWindows
import WindowsDesk
import WinSDK
import XCTest

/// On real Windows, with usbip-win2 installed (DS_USBIP_LIVE=1, docs/RELEASING.md): what a program records from the USB microphone
/// is the controller's sound, sample by sample, with the volume at 100 as Doubao sets it. What broke this before only shows here:
/// Windows' own volume up to +30 dB, a volume range it remembered from an older device, silence where sound came late.
///
/// It can run beside DS Control: a port, a name and a serial of its own, so nothing of the user's microphone is touched. The serial
/// is made from what Windows is told about the device: the same device leaves one record in Windows however often this runs, and a
/// changed one is new to Windows, which then cannot answer with the volume range it remembers from the one before (2026-12-28: with
/// one serial for all, the old faults passed). About half a minute.
final class USBIPMicrophoneLiveTests: XCTestCase {
    private static let identity: USBIPMicrophone.Identity = {
        let range = [USBIPMicrophone.quietest, USBIPMicrophone.loudest, USBIPMicrophone.volumeStep].flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        let told = SHA256.hex(USBIPMicrophone.device + USBIPMicrophone.configuration + range)
        return .init(product: 9, name: "Path Test Mic", serial: "DSC-PATH-\(told.prefix(8))")
    }()

    private func wait(_ seconds: Double, until: () -> Bool) -> Bool {
        let end = Monotonic.seconds() + seconds
        while Monotonic.seconds() < end { if until() { return true }; Thread.sleep(forTimeInterval: 0.05) }
        return until()
    }
    private func endpoint() -> String? { WindowsInputPin().inputDevices().first { $0.name.contains(Self.identity.name) }?.uid }

    func testAProgramRecordsTheControllersSoundAsItIs() throws {
        guard ProcessInfo.processInfo.environment["DS_USBIP_LIVE"] == "1", WindowsUSBIPMicrophone.installed else { throw XCTSkip("DS_USBIP_LIVE=1 with usbip-win2 installed") }
        CoInitializeEx(nil, DWORD(COINIT_MULTITHREADED.rawValue)); defer { CoUninitialize() }
        let lines = Lock(initialState: [String]()), heard = Lock(initialState: false)
        let server = WindowsUSBIPMicrophone(port: 3247, identity: Self.identity, log: { line in
            lines.withLock { $0.append(line) }
            if line.contains("有程序开始听") { heard.withLock { $0 = true } } else if line.contains("没有程序在听") { heard.withLock { $0 = false } }
        })
        let before = try CoreAudio.defaults()
        XCTAssertNil(endpoint(), "it is still there from another run")
        XCTAssertTrue(server.start())
        defer { server.stop() }
        server.attach()
        let result = Result {
            guard wait(20, until: { server.attached && self.endpoint() != nil }), let id = endpoint() else { return XCTFail("Windows does not list it: \(lines.withLock { $0 })") }
            Thread.sleep(forTimeInterval: 2)       // it is listed before it can record
            let volume = try CoreAudio.Volume(id), range = try volume.range(), was = try volume.level()
            print("USB microphone: Windows' volume goes from \(range.low) to \(range.high) dB")
            XCTAssertEqual(range.high, 0, "Windows can make the sound louder: at 100, where Doubao puts it, a voice is cut off at full scale")
            try volume.set(1)
            defer { try? volume.set(was) }
            try record(id, from: server, heard: { heard.withLock { $0 } }, late: 0)
            try record(id, from: server, heard: { heard.withLock { $0 } }, late: 0.67)
        }
        let detached = expectation(description: "usbip --stop")
        server.detach { _ in detached.fulfill() }
        wait(for: [detached], timeout: 30)
        XCTAssertTrue(wait(20) { self.endpoint() == nil }, "still listed")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(server.attached, "attached again by itself")
        XCTAssertEqual(try CoreAudio.defaults(), before, "the default devices are others now")
        try result.get()
    }

    /// Two seconds of a loud sound, as a program records it. `late`: over Hop, and that much of it held up in the middle.
    private func record(_ id: String, from server: WindowsUSBIPMicrophone, heard: () -> Bool, late: Double) throws {
        let name = late > 0 ? "\(late) s late" : "in time"
        let sound = (0..<96_000).map { i -> Float in let t = Double(i) / 48_000; return Float(0.9 * sin(2 * .pi * (200 + 400 * t) * t + 0.5)) }
        let expected = sound.map { Int16(max(-1, min(1, $0)) * 32767) }
        server.away(late > 0)
        XCTAssertTrue(wait(5) { !heard() })
        let program = try CoreAudio.Recorder(id)
        guard wait(10, until: heard) else { return XCTFail("\(name): Windows does not ask for sound") }
        Thread.sleep(forTimeInterval: 0.2)
        // Without Hop only 40 ms are held: this computer may stop this thread for longer, so the sound is a little ahead.
        let ahead = late > 0 ? 0 : 7_200, began = Monotonic.seconds()
        var at = 0, recorded: [Float] = []
        while Monotonic.seconds() - began < 3 + late {
            let passed = Monotonic.seconds() - began
            let ready = late > 0 && passed >= 1 && passed < 1 + late ? 48_000 : Int(passed * 48_000) + ahead
            while at < min(ready, sound.count) {
                let end = min(at + 480, sound.count)
                sound[at..<end].withUnsafeBufferPointer(server.write); at = end
            }
            try program.take { recorded += $0 }
            Thread.sleep(forTimeInterval: 0.004)
        }
        let first = recorded.firstIndex { $0 != 0 } ?? recorded.endIndex
        let got = recorded[first...].prefix(expected.count).map { Int(($0 * 32768).rounded()) }
        let same = zip(got, expected).filter { $0 == Int($1) }.count
        print("USB microphone, \(name): \(same) of \(expected.count) samples are the controller's")
        let wrong = zip(got, expected).enumerated().first { $1.0 != Int($1.1) }.map { "the first other one is number \($0): \($1.0) for \($1.1)" } ?? "\(got.count) came"
        XCTAssertEqual(same, expected.count, "\(name): a program hears another sound than the controller's; \(wrong)")
    }
}

/// The parts of Core Audio the check needs and the program does not: an endpoint's volume, and recording without the effects Windows
/// puts on a microphone. COM by hand: a method is a place in the object's table.
private enum CoreAudio {
    struct Failed: Error, CustomStringConvertible { let what: String, code: Int32; var description: String { "\(what): 0x" + String(UInt32(bitPattern: code), radix: 16) } }
    static func check(_ code: Int32, _ what: String) throws { if code < 0 { throw Failed(what: what, code: code) } }

    final class Object {
        let me: UnsafeMutableRawPointer
        init(_ me: UnsafeMutableRawPointer) { self.me = me }
        deinit { _ = method(2, as: (@convention(c) (UnsafeMutableRawPointer) -> UInt32).self)(me) }
        func method<T>(_ place: Int, as type: T.Type) -> T {
            unsafeBitCast(me.load(as: UnsafePointer<UnsafeRawPointer>.self)[place], to: type)
        }
        func call(_ place: Int, _ what: String) throws { try check(method(place, as: (@convention(c) (UnsafeMutableRawPointer) -> Int32).self)(me), what) }
    }
    private static func made(_ what: String, _ make: (UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32) throws -> Object {
        var out: UnsafeMutableRawPointer?
        try check(make(&out), what)
        guard let out else { throw Failed(what: what, code: -1) }
        return Object(out)
    }
    private static func guid(_ text: String) -> GUID { withUnsafeBytes(of: UUID(uuidString: text)!.uuid) { b in
        GUID(Data1: UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]), Data2: UInt16(b[4]) << 8 | UInt16(b[5]), Data3: UInt16(b[6]) << 8 | UInt16(b[7]),
             Data4: (b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    } }
    private static let everywhere: UInt32 = 23                              // CLSCTX_ALL
    private static func enumerator() throws -> Object {
        var kind = guid("BCDE0395-E52F-467C-8E3D-C4579291692E"), wanted = guid("A95664D2-9614-4F35-A746-DE8DB63617E6")
        return try made("MMDeviceEnumerator") { CoCreateInstance(&kind, nil, everywhere, &wanted, $0) }
    }
    /// The endpoint's `interface` (IMMDevice::Activate).
    private static func activate(_ id: String, _ interface: String) throws -> Object {
        let all = try enumerator()
        let device = try made("GetDevice") { out in Array(id.utf16 + [0]).withUnsafeBufferPointer {
            all.method(5, as: (@convention(c) (UnsafeMutableRawPointer, UnsafePointer<UInt16>?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32).self)(all.me, $0.baseAddress, out) } }
        var wanted = guid(interface)
        return try made("Activate") { device.method(3, as: (@convention(c) (UnsafeMutableRawPointer, UnsafePointer<GUID>, UInt32, UnsafeRawPointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32).self)(device.me, &wanted, everywhere, nil, $0) }
    }
    /// The default devices: what plays and what records, for each of the three uses Windows keeps apart. "" where there is none.
    static func defaults() throws -> [String] {
        let all = try enumerator()
        return try (0..<6).map { n in
            guard let device = try? made("GetDefaultAudioEndpoint", { all.method(4, as: (@convention(c) (UnsafeMutableRawPointer, Int32, Int32, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32).self)(all.me, Int32(n / 3), Int32(n % 3), $0) }) else { return "" }
            var id: UnsafeMutablePointer<UInt16>?
            try check(device.method(5, as: (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UnsafeMutablePointer<UInt16>?>) -> Int32).self)(device.me, &id), "GetId")
            defer { CoTaskMemFree(id) }
            return id.map { String(decodingCString: $0, as: UTF16.self) } ?? ""
        }
    }

    /// IAudioEndpointVolume.
    final class Volume {
        private let object: Object
        init(_ id: String) throws { object = try activate(id, "5CDF2C82-841E-4546-9722-0CF74078229A") }
        func range() throws -> (low: Float, high: Float) {
            var low = Float(0), high = Float(0), step = Float(0)
            try check(object.method(20, as: (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Int32).self)(object.me, &low, &high, &step), "GetVolumeRange")
            return (low, high)
        }
        func level() throws -> Float {
            var level = Float(0)
            try check(object.method(9, as: (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Float>) -> Int32).self)(object.me, &level), "GetMasterVolumeLevelScalar")
            return level
        }
        func set(_ level: Float) throws {
            try check(object.method(7, as: (@convention(c) (UnsafeMutableRawPointer, Float, UnsafeRawPointer?) -> Int32).self)(object.me, level, nil), "SetMasterVolumeLevelScalar")
        }
    }

    /// IAudioClient2 in raw mode, 48 kHz mono, a second of buffer.
    final class Recorder {
        private let client: Object, capture: Object
        init(_ id: String) throws {
            let client = try activate(id, "726778CD-F60A-4EDA-82DE-E47610CD78AA")
            self.client = client
            let me = client.me
            var properties: [Int32] = [16, 0, 0, 1]                        // AudioClientProperties: its size, no offload, no category, raw
            try check(client.method(16, as: (@convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Int32).self)(me, &properties), "raw mode")
            var format: [UInt16] = [3, 1, 48_000, 0, UInt16(192_000 & 0xFFFF), UInt16(192_000 >> 16), 4, 32, 0]      // WAVEFORMATEX: float, mono
            try check(client.method(3, as: (@convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Int64, Int64, UnsafeRawPointer, UnsafeRawPointer?) -> Int32).self)(me, 0, 0x8800_0000, 10_000_000, 0, &format, nil), "Initialize")
            var wanted = guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317")
            capture = try made("IAudioCaptureClient") { client.method(14, as: (@convention(c) (UnsafeMutableRawPointer, UnsafePointer<GUID>, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32).self)(me, &wanted, $0) }
            try client.call(10, "Start")
        }
        deinit { try? client.call(11, "Stop") }
        /// Everything that has come since.
        func take(_ block: ([Float]) -> Void) throws {
            while true {
                var data: UnsafeMutablePointer<Float>?, count = UInt32(0), flags = UInt32(0)
                let code = capture.method(3, as: (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>, UnsafeRawPointer?, UnsafeRawPointer?) -> Int32).self)(capture.me, &data, &count, &flags, nil, nil)
                try check(code, "GetBuffer")
                guard code == 0 else { return }                             // AUDCLNT_S_BUFFER_EMPTY
                block(flags & 2 != 0 ? [Float](repeating: 0, count: Int(count)) : Array(UnsafeBufferPointer(start: data, count: Int(count))))
                try check(capture.method(4, as: (@convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32).self)(capture.me, count), "ReleaseBuffer")
            }
        }
    }
}
