import DSConfig
import DSBase
import DSAudio
import Foundation
import PlatformWindows
import WindowsDesk
import WinSDK
import XCTest

/// XP-302, D4: the USB microphone's server on 127.0.0.1, with a real socket. Who connected is told by the system's
/// table of connections; only usbip-win2 (its driver or its tool) is served, and here the test stands in for it.
final class USBIPMicrophoneServerTests: XCTestCase {
    private func dial(_ port: UInt16) -> SOCKET? {
        var data = WSADATA(); WSAStartup(0x0202, &data)
        let s = socket(AF_INET, SOCK_STREAM, Int32(IPPROTO_TCP.rawValue))
        guard s != INVALID_SOCKET else { return nil }
        var address = sockaddr_in()
        address.sin_family = ADDRESS_FAMILY(AF_INET); address.sin_port = port.bigEndian
        address.sin_addr.S_un.S_addr = UInt32(0x7F00_0001).bigEndian
        let made = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, Int32(MemoryLayout<sockaddr_in>.size)) } }
        if made != 0 { closesocket(s); return nil }
        var wait = DWORD(3000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, withUnsafeBytes(of: &wait) { $0.baseAddress!.assumingMemoryBound(to: CChar.self) }, 4)
        return s
    }
    private func receive(_ s: SOCKET, _ count: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count), got = 0
        while got < count {
            let n = out.withUnsafeMutableBytes { recv(s, $0.baseAddress!.advanced(by: got).assumingMemoryBound(to: CChar.self), Int32(count - got), 0) }
            if n <= 0 { break }
            got += Int(n)
        }
        return Array(out.prefix(got))
    }

    func testOnlyTheProgramItTrustsIsServed() throws {
        let port = UInt16(41_000 + Int.random(in: 0..<2000)), me = GetCurrentProcessId()
        var asked: [UInt32] = [], trusting = false
        let lock = NSLock()
        let server = WindowsUSBIPMicrophone(port: port, trust: { owner in lock.lock(); defer { lock.unlock() }; asked.append(owner); return trusting }, log: { _ in })
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let list: [UInt8] = [0x01, 0x11, 0x80, 0x05, 0, 0, 0, 0]

        let refused = try XCTUnwrap(dial(port))
        _ = list.withUnsafeBytes { send(refused, $0.baseAddress!.assumingMemoryBound(to: CChar.self), 8, 0) }
        XCTAssertEqual(receive(refused, 8), [], "not served")
        closesocket(refused)
        lock.lock(); XCTAssertEqual(asked, [me], "the system says the test made the connection"); trusting = true; lock.unlock()

        let served = try XCTUnwrap(dial(port))
        _ = list.withUnsafeBytes { send(served, $0.baseAddress!.assumingMemoryBound(to: CChar.self), 8, 0) }
        let reply = receive(served, 8 + 4 + 312 + 8)
        XCTAssertEqual(reply.count, 332)
        XCTAssertEqual(Array(reply.prefix(4)), [0x01, 0x11, 0x00, 0x05])
        closesocket(served)

        // Its driver keeps trying after the end: it is turned away.
        server.detach()
        let again = try XCTUnwrap(dial(port))
        _ = list.withUnsafeBytes { send(again, $0.baseAddress!.assumingMemoryBound(to: CChar.self), 8, 0) }
        XCTAssertEqual(receive(again, 8), [], "not after detach")
        closesocket(again)
    }
    /// What the controller sends is what the host gets, through the socket and the clock: as loud as it came, and nothing else done to it.
    func testTheControllersSoundGoesOutAsItCame() throws {
        let port = UInt16(43_000 + Int.random(in: 0..<2000))
        let server = WindowsUSBIPMicrophone(port: port, trust: { _ in true }, log: { _ in })
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let host = try XCTUnwrap(dial(port))
        defer { closesocket(host) }
        func say(_ bytes: [UInt8]) { _ = bytes.withUnsafeBytes { send(host, $0.baseAddress!.assumingMemoryBound(to: CChar.self), Int32(bytes.count), 0) } }
        func words(_ v: UInt32...) -> [UInt8] { v.flatMap { [UInt8($0 >> 24), UInt8($0 >> 16 & 0xFF), UInt8($0 >> 8 & 0xFF), UInt8($0 & 0xFF)] } }
        say([0x01, 0x11, 0x80, 0x03, 0, 0, 0, 0] + Array("1-1".utf8) + [UInt8](repeating: 0, count: 29))
        XCTAssertEqual(receive(host, 320).count, 320)
        say(words(1, 1, 0x10001, 0, 0, 0, 0, 0, .max, 0) + [0x01, 11, 1, 0, 1, 0, 0, 0])            // a program begins to listen
        XCTAssertEqual(receive(host, 48).count, 48)
        let sound = [0.001, 0.25, -0.5, 0.9, -0.99, 1.5, -1.5].map { Float($0) }, block = (0..<1920).map { sound[$0 % sound.count] }
        block.withUnsafeBufferPointer(server.write)
        say(words(1, 2, 0x10001, 1, 1, 0, 3840, 0, 40, 0) + [UInt8](repeating: 0, count: 8) + (0..<40).flatMap { words($0 * 96, 96, 0, 0) })
        let reply = receive(host, 48 + 3840 + 640)
        XCTAssertEqual(reply.count, 48 + 3840 + 640)
        XCTAssertEqual(stride(from: 48, to: min(reply.count, 48 + 3840), by: 2).map { Int16(bitPattern: UInt16(reply[$0]) | UInt16(reply[$0 + 1]) << 8) },
                       block.map { Int16(max(-1, min(1, $0)) * 32767) })
    }
    /// The lock finds the microphone over Bluetooth by its name: Windows gives an endpoint no fixed id.
    func testTheLockFindsItOverBluetooth() {
        let own = MicrophoneLock.Device(id: 1, uid: "{a}", name: "Microphone (2- \(USBIPMicrophone.name))"), other = MicrophoneLock.Device(id: 2, uid: "{b}", name: "Microphone Array")
        XCTAssertEqual(MicrophoneLock.target([other, own], fallback: nil, transport: .bluetooth, isOwn: { $0.name.contains(USBIPMicrophone.name) }), own)
    }
}

/// On the machine (DS_USBIP_KEYBOARD_LIVE=1, usbip-win2 and Doubao installed): DS Control's own USB keyboard holds the
/// key Doubao is set to, and Doubao, which skips injected keys, starts recording.
final class USBIPKeyboardLiveTests: XCTestCase {
    func testDoubaoRecordsWhileTheUSBKeyboardHoldsItsKey() throws {
        guard ProcessInfo.processInfo.environment["DS_USBIP_KEYBOARD_LIVE"] == "1", WindowsUSBIPMicrophone.installed else { throw XCTSkip("DS_USBIP_KEYBOARD_LIVE=1") }
        let doubao = try XCTUnwrap(WindowsDoubao()), keys = try XCTUnwrap(DoubaoKeys.current())
        print("keys: \(keys)")
        let keyboard = WindowsUSBIPKeyboard(port: 3243)
        XCTAssertTrue(keyboard.start())
        defer { keyboard.stop() }
        keyboard.attach()
        let end = Date().addingTimeInterval(20)
        while !keyboard.ready, Date() < end { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(keyboard.ready, "Windows reads the keyboard")
        Thread.sleep(forTimeInterval: 1.5)
        print("before: \(doubao.state())")
        XCTAssertTrue(keyboard.press(keys.hold, true))
        var states: [String] = []
        for _ in 0..<12 { Thread.sleep(forTimeInterval: 0.25); states.append("\(doubao.state())") }
        keyboard.press(keys.hold, false)
        for _ in 0..<8 { Thread.sleep(forTimeInterval: 0.25); states.append("\(doubao.state())") }
        print("states: \(states)")
        // The toggle: on, then off again.
        for _ in 0..<2 {
            Thread.sleep(forTimeInterval: 2)
            print("toggle \(Date())")
            XCTAssertTrue(keyboard.press(keys.toggle, true))
            Thread.sleep(forTimeInterval: 0.06)
            keyboard.press(keys.toggle, false)
        }
        Thread.sleep(forTimeInterval: 2)
        let detached = expectation(description: "detach")
        keyboard.detach { _ in detached.fulfill() }
        wait(for: [detached], timeout: 20)
    }
}
