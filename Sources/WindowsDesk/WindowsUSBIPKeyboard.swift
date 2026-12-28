// 2026-12-22 (XP-310): DS Control's own USB keyboard, for the voice keys (Doubao: left Alt held, right Alt+Space to toggle),
// which Doubao 1.2 takes only from real keyboards. Served on 127.0.0.1 over USB/IP (DSAudio's USBIPKeyboard) and attached by usbip-win2, as
// the controller's microphone is (WindowsUSBIPMicrophone).
import CWinShim
import DSAudio
import DSBase
import DSConfig
import Foundation
import PlatformWindows

package final class WindowsUSBIPKeyboard: @unchecked Sendable {
    package static let port: UInt16 = 3242

    private let device = USBIPKeyboard()
    private let log: (String) -> Void, port: UInt16, trust: (UInt32) -> Bool
    private let state = Lock(initialState: (connection: UnsafeMutableRawPointer?.none, running: false))
    private let writing = NSLock()

    package init(port: UInt16 = WindowsUSBIPKeyboard.port, trust: @escaping (UInt32) -> Bool = WindowsUSBIPMicrophone.trusted,
                 log: @escaping (String) -> Void = { print($0) }) {
        self.port = port; self.trust = trust; self.log = log
    }

    /// Windows has the keyboard and reads it.
    package var ready: Bool { state.withLock { $0.connection != nil } && device.ready }

    /// Holds the keys (true) or lets them go. False when the keyboard is not there or has no such key.
    @discardableResult package func press(_ keys: [Key], _ down: Bool) -> Bool {
        let usages = keys.compactMap(\.hidUsage)
        guard !keys.isEmpty, usages.count == keys.count, usages.allSatisfy({ (1...0x65).contains($0) || (0xE0...0xE7).contains($0) }),
              device.ready, let connection = state.withLock({ $0.connection }) else { return false }
        for report in USBIPKeyboard.reports(usages, down: down) {
            for reply in device.set(modifiers: report.modifiers, keys: report.keys) where !send(connection, reply) { return false }
        }
        return true
    }

    @discardableResult package func start() -> Bool {
        var error: UInt32 = 0
        guard state.withLock({ !$0.running }), let listener = ds5_usbip_listen(port, &error) else {
            if error != 0 { log("语音键盘：127.0.0.1:\(port) 用不了（\(error)）") }
            return false
        }
        state.withLock { $0.running = true }
        let thread = Thread { [weak self] in self?.accept(listener) }
        thread.name = "ds-control.usbip.keyboard"
        thread.start()
        return true
    }
    package func stop() {
        let connection = state.withLock { s -> UnsafeMutableRawPointer? in s.running = false; return s.connection }
        if let connection { ds5_usbip_interrupt(connection) }
    }

    private func accept(_ listener: UnsafeMutableRawPointer) {
        while state.withLock({ $0.running }) {
            var owner: UInt32 = 0
            guard let connection = ds5_usbip_accept(listener, 250, &owner) else { continue }
            guard trust(owner) else { log("语音键盘：拒绝了进程 \(owner) 的连接"); ds5_usbip_close(connection); continue }
            serve(connection)
            state.withLock { $0.connection = nil }
            ds5_usbip_close(connection)
            device.ended()
        }
        ds5_usbip_listener_close(listener)
    }

    private func read(_ connection: UnsafeMutableRawPointer, _ count: Int) -> [UInt8]? {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: count)
        return ds5_usbip_read(connection, &bytes, UInt32(count)) == 1 ? bytes : nil
    }
    private func send(_ connection: UnsafeMutableRawPointer, _ bytes: [UInt8]) -> Bool {
        writing.lock(); defer { writing.unlock() }
        return ds5_usbip_write(connection, bytes, UInt32(bytes.count)) == 1
    }

    private func serve(_ connection: UnsafeMutableRawPointer) {
        guard let header = read(connection, 8), let opening = USBIPMicrophone.opening(header),
              let body = read(connection, opening.more) else { return }
        let answer = device.answer(code: opening.code, body: body)
        guard send(connection, answer.reply), answer.imported else { return }
        state.withLock { $0.connection = connection }
        log("语音键盘：已接上")
        while let header = read(connection, 48), let more = USBIPMicrophone.following(header), let rest = read(connection, more) {
            for reply in device.handle(header, rest) where !send(connection, reply) { return }
        }
        log("语音键盘：断开了")
    }

    package func attach(done: @escaping (Int32) -> Void = { _ in }) { usbip(["attach", "-r", "127.0.0.1", "-b", USBIPKeyboard.busID], done) }
    package func detach(done: @escaping (Int32) -> Void = { _ in }) {
        usbip(["attach", "-r", "127.0.0.1", "-b", USBIPKeyboard.busID, "--stop"]) { [weak self] status in
            if let connection = self?.state.withLock({ $0.connection }) { ds5_usbip_interrupt(connection) }
            done(status)
        }
    }
    private func usbip(_ arguments: [String], _ done: @escaping (Int32) -> Void) {
        guard WindowsUSBIPMicrophone.installed else { return done(-1) }
        WindowsQuiet.run(WindowsUSBIPMicrophone.tool, ["-t", "\(port)"] + arguments) { [log] status in
            log("语音键盘：usbip \(arguments.last == "--stop" ? "--stop" : "attach") 结束（\(status)）")
            done(status)
        }
    }
}
