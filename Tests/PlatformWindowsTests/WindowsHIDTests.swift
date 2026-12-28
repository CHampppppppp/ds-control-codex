import DSBase
import Foundation
import PAL
@testable import PlatformWindows
import XCTest

/// XP-203: what becomes of controllers that come, go, fall silent, restart and are on two links. The system is a stand-in.
final class WindowsHIDTests: XCTestCase {
    private var engine: WindowsEngineLoop!
    override func setUp() { engine = WindowsEngineLoop(); XCTAssertTrue(engine.start()) }
    override func tearDown() { XCTAssertTrue(engine.stop()); engine = nil }

    private static let address = "a1b2c3d4e5f6"
    private static let usb = HIDInterface(path: "usb", vendor: 0x054C, product: 0x0CE6, usagePage: 1, usage: 5,
                                          inputLength: 64, outputLength: 48, featureLength: 64, bus: "USB")
    private static let bluetooth = HIDInterface(path: "bt", vendor: 0x054C, product: 0x0CE6, usagePage: 1, usage: 5,
                                                inputLength: 78, outputLength: 547, featureLength: 547, serial: address, bus: "BTHENUM")
    private static let full: [UInt8] = [0x31] + [UInt8](repeating: 0, count: 77), short: [UInt8] = [0x01] + [UInt8](repeating: 0, count: 77)

    private final class FakeFile: HIDFile, @unchecked Sendable {
        struct State { var reads: [HIDRead] = [], writes: [[UInt8]] = [], result = HIDCode.success, closed = 0, slow = 0.0, features: [UInt8: [UInt8]] = [:] }
        let state: Lock<State>
        init(_ features: [UInt8: [UInt8]]) { state = Lock(initialState: State(features: features)) }
        func give(_ read: HIDRead) { state.withLock { $0.reads.append(read) } }
        func read(milliseconds: UInt32) -> HIDRead {
            let end = Date(timeIntervalSinceNow: Double(milliseconds) / 1000)
            repeat {
                if let read = state.withLock({ $0.reads.isEmpty ? nil : $0.reads.removeFirst() }) { return read }
                Thread.sleep(forTimeInterval: 0.001)
            } while Date() < end
            return .nothing
        }
        func write(_ bytes: [UInt8]) -> HIDResult {
            Thread.sleep(forTimeInterval: state.withLock { $0.slow })
            return state.withLock { $0.writes.append(bytes); return $0.result }
        }
        func feature(_ id: UInt8, length: Int) -> [UInt8]? { state.withLock { $0.features[id] } }
        func close() { state.withLock { $0.closed += 1 } }
    }
    private final class FakeDriver: HIDDriver, @unchecked Sendable {
        struct State {
            var present: [HIDInterface] = [], files: [(path: String, file: FakeFile)] = [], changed: (@Sendable () -> Void)?
            /// How many calibration reads a Bluetooth controller refuses first.
            var refusals = 0, opens = 0
            /// The Bluetooth connections that were ended; nil when that cannot be done.
            var ended: [String]?
        }
        let state = Lock(initialState: State())
        func set(_ present: [HIDInterface], refusals: Int = 0) {
            state.withLock { $0.present = present; $0.refusals = refusals; return $0.changed }?()
        }
        func interfaces() -> [HIDInterface] { state.withLock { $0.present } }
        func open(_ path: String) -> (any HIDFile)? {
            state.withLock { state in
                state.opens += 1
                // The pairing report: its id, then the address lowest byte first.
                var features: [UInt8: [UInt8]] = [0x05: [0x05], 0x09: [0x09, 0xF6, 0xE5, 0xD4, 0xC3, 0xB2, 0xA1, 0]]
                if path == "bt", state.refusals > 0 { state.refusals -= 1; features = [:] }
                let file = FakeFile(features)
                state.files.append((path, file))
                return file
            }
        }
        func watch(_ changed: @escaping @Sendable () -> Void) -> (() -> Void)? {
            state.withLock { $0.changed = changed }
            return { [self] in state.withLock { $0.changed = nil } }
        }
        func disconnect(_ address: String) -> Bool {
            state.withLock { state in
                guard state.ended != nil else { return false }
                state.ended!.append(address); state.present.removeAll { $0.path == "bt" }
                return true
            }
        }
        func last(_ path: String) -> FakeFile? { state.withLock { $0.files.last { $0.path == path }?.file } }
    }

    /// The events in order, "+USB" and "-1" with ids counted from the first; and the endpoints.
    private final class Seen: @unchecked Sendable {
        let state = Lock(initialState: (events: [String](), endpoints: [HIDEndpoint](), reports: [[UInt8]]()))
        var events: [String] { state.withLock { $0.events } }
        var reports: [[UInt8]] { state.withLock { $0.reports } }
        var endpoint: HIDEndpoint? { state.withLock { $0.endpoints.last } }
    }
    private func wait(_ what: String, _ until: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date(timeIntervalSinceNow: 10)
        while Date() < end {
            if until() { return }
            Thread.sleep(forTimeInterval: 0.002)
        }
        XCTFail(what, file: file, line: line)
    }
    private func onEngine(_ work: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        engine.post { work(); done.signal() }
        done.wait()
    }

    private func running(silence: Double = 0.4, isMicrophone: @escaping ([UInt8]) -> Bool = { _ in false },
                         _ body: (FakeDriver, HIDMonitor, Seen) throws -> Void) rethrows {
        let driver = FakeDriver(), seen = Seen(), engine = engine!
        var timing = HIDTiming()
        timing.silence = silence; timing.slice = 0.02; timing.retry = 0.01; timing.retryAtMost = 0.05
        let monitor = HIDMonitor(driver: driver, wanted: { $0.usagePage == 1 && $0.usage == 5 }, engine: engine, timing: timing, isMicrophone: isMicrophone)
        onEngine {
            XCTAssertEqual(monitor.start(matched: { endpoint in
                XCTAssertTrue(engine.isOnEngine)
                seen.state.withLock { $0.events.append("+" + endpoint.transport); $0.endpoints.append(endpoint) }
                _ = endpoint.subscribeInput? { report in
                    XCTAssertTrue(engine.isOnEngine)
                    seen.state.withLock { $0.reports.append(report.bytes) }
                }
            }, removed: { id in
                seen.state.withLock { state in
                    state.events.append("-" + (state.endpoints.first { $0.id == id }?.transport ?? "?"))
                }
            }), HIDCode.success)
        }
        try body(driver, monitor, seen)
        onEngine { monitor.stop() }
        // Every file that was opened is closed, once.
        wait("closed") { driver.state.withLock { $0.files }.allSatisfy { $0.file.state.withLock { $0.closed } == 1 } }
    }

    func testReportsArriveOnTheEngineInOrder() {
        running { driver, monitor, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            let sent = (0..<200).map { [UInt8(1), UInt8($0)] }
            for bytes in sent { driver.last("usb")!.give(.report(bytes)) }
            wait("reports") { seen.reports.count == 200 }
            XCTAssertEqual(seen.reports, sent)
            onEngine { XCTAssertEqual(monitor.scan().map(\.transport), ["USB"]) }
        }
    }

    func testAFailedReadIsAnEndAndItIsLookedForAgain() {
        running { driver, monitor, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            let first = seen.endpoint!.id
            driver.state.withLock { $0.present = [] }
            driver.last("usb")!.give(.failed(0x48F))
            wait("went") { seen.events == ["+USB", "-USB"] }
            onEngine { XCTAssertTrue(monitor.scan().isEmpty) }
            XCTAssertEqual(seen.endpoint!.write([2]), HIDCode.notReady)
            driver.set([Self.usb])
            wait("again") { seen.events == ["+USB", "-USB", "+USB"] }
            XCTAssertNotEqual(seen.endpoint!.id, first)
        }
    }

    /// Switched off: nothing fails and nothing is removed, the reports only stop; it answers again after a while.
    func testASilentBluetoothControllerIsGoneAndComesBack() {
        running(silence: 0.1) { driver, _, seen in
            driver.set([Self.bluetooth])
            wait("came") { seen.events.first == "+Bluetooth" }
            driver.last("bt")!.give(.report(Self.full))
            driver.state.withLock { $0.refusals = 5 }
            wait("went") { seen.events.prefix(2) == ["+Bluetooth", "-Bluetooth"] }
            wait("again") { seen.events.prefix(3) == ["+Bluetooth", "-Bluetooth", "+Bluetooth"] }
            XCTAssertGreaterThanOrEqual(driver.state.withLock { $0.opens }, 7, "once, five refused, once more")
        }
    }

    func testASilentCableIsNotAnEnd() {
        running(silence: 0.05) { driver, _, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            Thread.sleep(forTimeInterval: 0.3)
            XCTAssertEqual(seen.events, ["+USB"])
        }
    }

    /// Switched off and on before the silence was over: short reports on the old handle.
    func testShortReportsAfterFullOnesAreARestart() {
        running(silence: 30) { driver, _, seen in
            driver.set([Self.bluetooth])
            wait("came") { seen.events == ["+Bluetooth"] }
            for bytes in [Self.short, Self.full, Self.short] { driver.last("bt")!.give(.report(bytes)) }
            wait("restarted") { seen.events == ["+Bluetooth", "-Bluetooth", "+Bluetooth"] }
            XCTAssertEqual(seen.reports, [Self.full], "short reports never reach the runtime")
        }
    }

    /// The coils do not move over the cable while the Bluetooth link lives.
    /// One controller on both links is used over its cable; its live Bluetooth link carries only the coil audio, and
    /// takes over when the cable goes.
    func testOneControllerOnTwoLinksIsUsedOverItsCable() {
        running(silence: 30) { driver, _, seen in
            func speaking(_ what: String, _ until: () -> Bool) {
                wait(what) { driver.last("bt")?.give(.report(Self.full)); return until() }
            }
            func audio() -> (([UInt8]) -> HIDResult)? {
                var writer: (([UInt8]) -> HIDResult)?
                onEngine { writer = seen.state.withLock { $0.endpoints.last { $0.transport == "USB" } }?.bluetoothAudio() }
                return writer
            }
            driver.set([Self.usb, Self.bluetooth])
            speaking("the link carries the coils") { audio() != nil }
            XCTAssertEqual(seen.events, ["+USB"])
            XCTAssertEqual(audio()?([0x32, 1]), HIDCode.success)
            wait("written to the link") { driver.last("bt")!.state.withLock { $0.writes.first?.prefix(2) == [0x32, 1] } }
            XCTAssertEqual(driver.last("bt")!.state.withLock { $0.writes.first?.count }, 547, "as long as the link wants")

            driver.last("bt")!.give(.failed(1167))          // the link ends, the interface stays listed
            wait("the coils go back to the cable") { audio() == nil }
            Thread.sleep(forTimeInterval: 0.2)
            XCTAssertEqual(seen.events, ["+USB"], "the link is nothing to the runtime")
            speaking("the link speaks again") { audio() != nil }

            driver.set([Self.bluetooth])
            wait("the link takes over") { seen.events == ["+USB", "-USB", "+Bluetooth"] }
            let opens = driver.state.withLock { $0.opens }
            driver.set([Self.usb, Self.bluetooth])
            wait("the cable again") { seen.events == ["+USB", "-USB", "+Bluetooth", "-Bluetooth", "+USB"] }
            wait("the same link carries the coils") { audio() != nil }
            XCTAssertEqual(driver.state.withLock { $0.opens }, opens + 1, "only the cable was opened")
        }
    }

    /// Its microphone and coils are dead on the cable while the Bluetooth link lives: the link is ended, whichever came first.
    func testTheCableEndsTheBluetoothLink() {
        running(silence: 30) { driver, _, seen in
            driver.state.withLock { $0.ended = [] }
            driver.set([Self.bluetooth])
            wait("Bluetooth") { seen.events == ["+Bluetooth"] }
            driver.set([Self.usb, Self.bluetooth])
            wait("the cable") { seen.events == ["+Bluetooth", "-Bluetooth", "+USB"] }
            XCTAssertEqual(driver.state.withLock { $0.ended }, ["a1b2c3d4e5f6"])
            onEngine { XCTAssertNil(seen.endpoint?.bluetoothAudio(), "the coils are the cable's") }
            driver.set([Self.usb, Self.bluetooth])          // it comes back while on the cable
            wait("ended again") { driver.last("bt")?.give(.report(Self.full)); return driver.state.withLock { $0.ended?.count == 2 } }
            driver.set([Self.usb, Self.bluetooth])          // and again: left alone, for the coils only
            var carries = false
            wait("kept") { driver.last("bt")?.give(.report(Self.full)); onEngine { carries = seen.endpoint?.bluetoothAudio() != nil }; return carries }
            XCTAssertEqual(driver.state.withLock { $0.ended?.count }, 2)
            XCTAssertEqual(seen.events, ["+Bluetooth", "-Bluetooth", "+USB"], "the link is nothing to the runtime")
        }
    }

    func testTwoControllersAreTwo() {
        running(silence: 30) { driver, monitor, seen in
            var other = Self.bluetooth
            other.serial = "00:11:22:33:44:55"
            driver.set([other, Self.usb])
            wait("both") { seen.events.sorted() == ["+Bluetooth", "+USB"] }
            onEngine { XCTAssertEqual(monitor.scan().count, 2) }
        }
    }

    func testOnlyTheWantedInterfaces() {
        running { driver, _, seen in
            var pad = Self.usb
            pad.path = "other"; pad.usagePage = 0xFF00
            driver.set([pad, Self.usb])
            wait("came") { seen.events == ["+USB"] }
            XCTAssertEqual(driver.state.withLock { $0.opens }, 1)
        }
    }

    func testAWriteDoesNotHoldTheCallerAndIsAsLongAsTheDeviceWants() {
        running { driver, _, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            let file = driver.last("usb")!, endpoint = seen.endpoint!
            file.state.withLock { $0.slow = 0.05 }
            let began = Date()
            XCTAssertEqual(endpoint.write([2, 7]), HIDCode.success)
            XCTAssertEqual(endpoint.write([UInt8](repeating: 3, count: 63)), HIDCode.success)
            XCTAssertLessThan(Date().timeIntervalSince(began), 0.04)
            wait("written") { file.state.withLock { $0.writes.count } == 2 }
            XCTAssertEqual(file.state.withLock { $0.writes }, [[2, 7] + [UInt8](repeating: 0, count: 46), [UInt8](repeating: 3, count: 48)])
            XCTAssertEqual(endpoint.write([]), HIDCode.badArgument)
        }
    }

    func testAFailedWriteIsToldToTheNextCaller() {
        running { driver, _, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            let file = driver.last("usb")!, endpoint = seen.endpoint!
            file.state.withLock { $0.result = 31 }
            XCTAssertEqual(endpoint.write([2]), HIDCode.success)
            wait("written") { file.state.withLock { $0.writes.count } == 1 }
            file.state.withLock { $0.result = HIDCode.success }
            wait("told") { endpoint.write([2]) == 31 }
            XCTAssertEqual(endpoint.write([2]), HIDCode.success)
        }
    }

    func testADeviceThatDoesNotKeepUpRefuses() {
        running { driver, _, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            driver.last("usb")!.state.withLock { $0.slow = 0.2 }
            let results = (0..<HIDDevice.mostWaiting + 5).map { _ in seen.endpoint!.write([2]) }
            XCTAssertEqual(results.last, HIDCode.notReady)
            driver.last("usb")!.state.withLock { $0.slow = 0 }
        }
    }

    /// The last thing the runtime sends before it stops (lights off, triggers loose) still goes out.
    func testWhatWasSentBeforeTheStopIsWritten() {
        let driver = FakeDriver(), seen = Seen()
        // Longer than the App waits: a busy computer must not decide this.
        var timing = HIDTiming(); timing.drain = 10
        let monitor = HIDMonitor(driver: driver, wanted: { _ in true }, engine: engine, timing: timing, isMicrophone: { _ in false })
        driver.set([Self.usb])
        onEngine {
            _ = monitor.start(matched: { endpoint in seen.state.withLock { $0.endpoints.append(endpoint) } }, removed: { _ in })
        }
        wait("came") { seen.endpoint != nil }
        let file = driver.last("usb")!
        file.state.withLock { $0.slow = 0.01 }
        onEngine {
            for number in 1...5 { XCTAssertEqual(seen.endpoint!.write([2, UInt8(number)]), HIDCode.success) }
            monitor.stop()
            XCTAssertEqual(file.state.withLock { $0.writes.map { $0[1] } }, [1, 2, 3, 4, 5])
        }
    }

    func testMicrophoneReportsGoOnlyToTheMicrophone() {
        running(silence: 30, isMicrophone: { $0[1] == 2 }) { driver, _, seen in
            driver.set([Self.bluetooth])
            wait("came") { seen.events == ["+Bluetooth"] }
            let heard = Lock(initialState: 0), engine = engine!
            seen.endpoint!.microphoneReports! { _ in
                XCTAssertFalse(engine.isOnEngine)
                heard.withLock { $0 += 1 }
            }
            let file = driver.last("bt")!
            var microphone = Self.full
            microphone[1] = 2
            file.give(.report(microphone)); file.give(.report(Self.full))
            wait("both") { heard.withLock { $0 } == 1 && seen.reports.count == 1 }
            XCTAssertEqual(seen.reports, [Self.full])
        }
    }

    func testStartedAgainAfterAStop() {
        running { driver, monitor, seen in
            driver.set([Self.usb])
            wait("came") { seen.events == ["+USB"] }
            onEngine {
                monitor.stop()
                XCTAssertTrue(monitor.scan().isEmpty)
                _ = monitor.start(matched: { _ in seen.state.withLock { $0.events.append("second") } }, removed: { _ in })
            }
            wait("again") { seen.events == ["+USB", "second"] }
        }
    }

    /// With a real controller on this machine: DSC_CONTROLLER=1 swift test --filter testARealController. It only
    /// listens, and writes one report that changes nothing (no flag set), so whoever holds the controller sees nothing.
    func testARealController() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_CONTROLLER"] == "1", "needs a controller")
        for round in 1...3 {
            let system = WindowsHID.system(vendor: 0x054C, products: [0x0CE6, 0x0DF2], usagePage: 1, usage: 5, engine: engine, isMicrophone: { _ in false })
            let seen = Seen()
            onEngine {
                XCTAssertEqual(system.start({ endpoint in
                    seen.state.withLock { $0.events.append(endpoint.transport); $0.endpoints.append(endpoint) }
                    _ = endpoint.subscribeInput? { report in seen.state.withLock { $0.reports.append(report.bytes) } }
                }, { _ in seen.state.withLock { $0.events.append("gone") } }), HIDCode.success)
            }
            wait("a controller") { seen.reports.count > 0 }
            let endpoint = try XCTUnwrap(seen.endpoint), first = seen.reports.count, began = Date()
            Thread.sleep(forTimeInterval: 3)
            let rate = Double(seen.reports.count - first) / Date().timeIntervalSince(began)
            let usb = endpoint.link == .usb
            print("round \(round): \(seen.events), \(Int(rate)) reports a second, \(seen.reports[0].count) bytes, id \(seen.reports[0][0])")
            XCTAssertGreaterThan(rate, 120)
            XCTAssertTrue(seen.reports.allSatisfy { $0.first == (usb ? 0x01 : 0x31) })
            XCTAssertEqual(endpoint.readFeature?(5, 41)?.count, 41)
            if usb {
                XCTAssertEqual(endpoint.write([UInt8(2)] + [UInt8](repeating: 0, count: 62)), HIDCode.success)
                Thread.sleep(forTimeInterval: 0.05)
                XCTAssertEqual(endpoint.write([UInt8(2)] + [UInt8](repeating: 0, count: 62)), HIDCode.success, "the first one failed")
            }
            onEngine { system.stop() }
        }
    }
}
