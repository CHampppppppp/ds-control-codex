// XP-302, D4 (2026-12-22): the Bluetooth controller's microphone as a USB microphone for every program on Windows.
// DS Control serves it over USB/IP on 127.0.0.1 (DSAudio's USBIPMicrophone is the device and the protocol); usbip-win2,
// once installed, attaches it while there is a controller, and Windows lists "DualSense Microphone (DS Control)" among its
// microphones: one device whichever way the controller is connected (2026-12-23), so a program that was set to it still
// hears the controller after the cable is plugged in. Over USB its sound is the controller's own USB microphone's.
//
// What it plays is what the controller's microphone sends, which it does only while DS Control's gate opens it
// (MIC-GATE: while the voice button is held or dictation is on): an open microphone takes most of the Bluetooth link,
// so a program that merely opens the device hears silence the rest of the time, as on a Mac.
//
// Only connections made by the system (usbip-win2's driver) or by its own usbip.exe are served.
import DSAudio
import DSBase
import DSRuntime
import Foundation
import CWinShim
import PAL
import PlatformWindows
import WinSDK

package final class WindowsUSBIPMicrophone: @unchecked Sendable {
    package static let port: UInt16 = 3240
    /// Where usbip-win2 puts its tool.
    package static var tool: String {
        (ProcessInfo.processInfo.environment["ProgramFiles"] ?? #"C:\Program Files"#) + #"\USBip\usbip.exe"#
    }
    package static var installed: Bool { FileManager.default.fileExists(atPath: tool) }

    private let device: USBIPMicrophone
    private let log: (String) -> Void, port: UInt16, trust: (UInt32) -> Bool
    private let state = Lock(initialState: (listener: UnsafeMutableRawPointer?.none, connection: UnsafeMutableRawPointer?.none, running: false))
    private let writing = NSLock(), leaving = Lock(initialState: false)

    /// `trust`: whether the process that connected is served (tests). `identity`: another device than the user's microphone (tests).
    package init(port: UInt16 = WindowsUSBIPMicrophone.port, identity: USBIPMicrophone.Identity = .own, trust: @escaping (UInt32) -> Bool = WindowsUSBIPMicrophone.trusted,
                 log: @escaping (String) -> Void = { print($0) }) {
        self.log = log; self.port = port; self.trust = trust; device = USBIPMicrophone(identity: identity)
        if ProcessInfo.processInfo.environment["DS_USBIP_TRACE"] == "1" { device.trace = { log("USB 麦克风 · \($0)") } }
        device.streaming = { [weak self] on in
            log("USB 麦克风：\(on ? "有程序开始听" : "没有程序在听了")")
            if !on, let self {
                if self.device.holes > 0 { log(AppLogEvent.usbHoles.rawValue) }
                if let late = AppLogEvent.usbLate(self.device.longestLate) { log(late.rawValue) }
            }
            self?.cable.async { self?.listened = on; self?.followCable() }
        }
    }

    // MARK: The cable

    /// The controller's own microphone while it is on its cable, not this one.
    static func controllerInput() -> AudioInputDevice? {
        WindowsInputPin().inputDevices().first { $0.name.contains("DualSense") && !$0.name.contains(USBIPMicrophone.name) }
    }
    /// The controller is on its cable (the desk says).
    package func wired(_ on: Bool) { cable.async { [self] in plugged = on; followCable() } }
    private let cable = DispatchQueue(label: "ds-control.usbip.cable")
    private var listened = false, plugged = false, source: WindowsMicrophone?      // `cable`'s
    /// While a program listens and the controller is on its cable, the controller's own microphone is recorded into this one.
    private func followCable() {
        guard listened, plugged else { source?.stop(); source = nil; return }
        if source?.running == true { return }
        source?.stop(); source = nil
        // Its endpoint comes a second or two after the controller: the desk asks again.
        guard let own = Self.controllerInput() else { return }
        let device = device, made = WindowsMicrophone(rate: USBIPMicrophone.rate, device: own.uid) { device.write($0) }
        do { try made.start(); source = made } catch { log("USB 麦克风：手柄的有线麦克风打不开（\(error)）") }
    }

    /// The controller is on the other computer (the desk says).
    package func away(_ on: Bool) { device.comesFromAway(on) }
    /// How far behind the controller the sound is that programs hear, in seconds.
    package var behind: Double { device.behind }

    /// The controller's sound, 48 kHz.
    package func write(_ block: UnsafeBufferPointer<Float>) {
        var pcm = [Int16](repeating: 0, count: block.count)
        for (i, sample) in block.enumerated() { pcm[i] = Int16(max(-1, min(1, sample)) * 32767) }
        pcm.withUnsafeBufferPointer(device.write)
    }

    // MARK: Serving

    /// Listens and serves until `stop`. False when the port is taken.
    @discardableResult package func start() -> Bool {
        var error: UInt32 = 0
        guard state.withLock({ !$0.running }), let listener = ds5_usbip_listen(port, &error) else {
            if error != 0 { log("USB 麦克风：127.0.0.1:\(port) 用不了（\(error)）") }
            return false
        }
        state.withLock { $0 = (listener, nil, true) }
        let thread = Thread { [weak self] in self?.accept(listener) }
        thread.name = "ds-control.usbip"
        thread.start()
        return true
    }
    package func stop() {
        let (listener, connection) = state.withLock { s -> (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) in
            s.running = false; return (s.listener, s.connection)
        }
        if let connection { ds5_usbip_interrupt(connection) }
        _ = listener
    }

    private func accept(_ listener: UnsafeMutableRawPointer) {
        while state.withLock({ $0.running }) {
            var owner: UInt32 = 0
            guard let connection = ds5_usbip_accept(listener, 250, &owner) else { continue }
            // Its driver connects again by itself when a connection ends: not after `detach`.
            guard !leaving.withLock({ $0 }) else { ds5_usbip_close(connection); continue }
            guard trust(owner) else {
                log("USB 麦克风：拒绝了进程 \(owner) 的连接")
                ds5_usbip_close(connection); continue
            }
            state.withLock { $0.connection = connection }
            serve(connection)
            state.withLock { $0.connection = nil }
            ds5_usbip_close(connection)
            device.ended()
        }
        ds5_usbip_listener_close(listener)
        state.withLock { $0.listener = nil }
    }

    /// The system (a driver's connection) or usbip-win2's own tool.
    package static func trusted(_ process: UInt32) -> Bool {
        if process == 4 { return true }
        guard process != 0, let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, process) else { return false }
        defer { CloseHandle(handle) }
        var path = [UInt16](repeating: 0, count: Int(MAX_PATH)), size = DWORD(path.count)
        guard QueryFullProcessImageNameW(handle, 0, &path, &size) else { return false }
        return String(decoding: path.prefix(Int(size)), as: UTF16.self).caseInsensitiveCompare(tool) == .orderedSame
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
        log("USB 麦克风：已接上")
        let done = Lock(initialState: false)
        let timer = Thread { [weak self] in self?.complete(connection, until: done) }
        timer.name = "ds-control.usbip.frames"
        timer.start()
        while let header = read(connection, 48), let more = USBIPMicrophone.following(header), let rest = read(connection, more) {
            if let reply = device.handle(header, rest, now: Monotonic.seconds()), !send(connection, reply) { break }
        }
        done.withLock { $0 = true }
        log("USB 麦克风：断开了")
    }

    /// Answers each isochronous transfer when its time has come, on a high-resolution timer. The clock has to be as fine:
    /// Foundation's uptime moves 15 ms at a time on Windows, and transfers answered by it can take less sound than has come.
    private func complete(_ connection: UnsafeMutableRawPointer, until done: Lock<Bool>) {
        let timer = CreateWaitableTimerExW(nil, nil, DWORD(0x2), DWORD(0x1F0003))   // CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS
        defer { if let timer { CloseHandle(timer) } }
        while !done.withLock({ $0 }) {
            let now = Monotonic.seconds()
            for reply in device.complete(now: now) where !send(connection, reply) { ds5_usbip_interrupt(connection); return }
            let wait = min(0.005, max(0.0005, (device.nextDue ?? now + 0.005) - now))
            if let timer {
                var due = LARGE_INTEGER(); due.QuadPart = -Int64(wait * 10_000_000)
                SetWaitableTimer(timer, &due, 0, nil, nil, false)
                WaitForSingleObject(timer, 50)
            } else { Thread.sleep(forTimeInterval: wait) }
        }
    }

    // MARK: Attaching

    /// Asks usbip-win2 to attach the microphone (when it is installed). Its driver then keeps it attached by itself,
    /// connecting again whenever the connection ends (DS Control restarted), until `detach`.
    package func attach(done: @escaping (Int32) -> Void = { _ in }) {
        leaving.withLock { $0 = false }
        usbip(["attach", "-r", "127.0.0.1", "-b", USBIPMicrophone.busID], done)
    }
    /// Ends the attached device. Its driver begins to connect again only after it saw the connection go, so it is told to
    /// stop once more then (2026-12-23: told only before, it was back half a minute later).
    package func detach(done: @escaping (Int32) -> Void = { _ in }) {
        leaving.withLock { $0 = true }
        if let connection = state.withLock({ $0.connection }) { ds5_usbip_interrupt(connection) }
        cable.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.leaving.withLock({ $0 }) else { return done(0) }
            self.usbip(["attach", "-r", "127.0.0.1", "-b", USBIPMicrophone.busID, "--stop"], done)
        }
    }
    private func usbip(_ arguments: [String], _ done: @escaping (Int32) -> Void) {
        guard Self.installed else { return done(-1) }
        WindowsQuiet.run(Self.tool, ["-t", "\(port)"] + arguments) { [log] status in
            log("USB 麦克风：usbip \(arguments.last == "--stop" ? "--stop" : "attach") 结束（\(status)）")
            done(status)
        }
    }
    /// Whether usbip-win2's driver has it attached now (`usbip port` names it).
    package var attached: Bool { connected }
    private var connected: Bool { state.withLock { $0.connection != nil } }
}
