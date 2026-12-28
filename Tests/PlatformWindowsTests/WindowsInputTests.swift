import DSBase
import Foundation
import PAL
import PALTesting
@testable import PlatformWindows
import WinSDK
import XCTest

/// XP-205: what each intent becomes, and what happens when it cannot arrive. The system is a stand-in.
final class WindowsInputTests: XCTestCase {
    private final class Desk: Screens {
        var all: [Screen]
        init(_ all: [Screen]) { self.all = all }
        func onChange(_ changed: @escaping () -> Void) -> Cancellation { Cancellation {} }
    }
    /// Runs what is due when the test lets time pass.
    private final class Loop: EngineLoop {
        var now = 0.0, items: [(id: Int, due: Double, every: Double?, work: () -> Void)] = [], next = 0
        var isOnEngine: Bool { true }
        func post(_ work: @escaping () -> Void) { _ = schedule(after: 0, repeating: nil, tolerance: 0, work) }
        func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation {
            next += 1
            let id = next
            items.append((id, now + after, repeating, work))
            return Cancellation { [weak self] in self?.items.removeAll { $0.id == id } }
        }
        func pass(_ seconds: Double) {
            let end = now + seconds
            while let item = items.min(by: { $0.due < $1.due }), item.due <= end + 1e-9 {
                now = max(now, item.due)
                items.removeAll { $0.id == item.id }
                if let every = item.every { items.append((item.id, item.due + every, every, item.work)) }
                item.work()
            }
            now = end
        }
    }
    private final class Bench {
        var sent: [RawInput] = [], calls = 0, takes = true, cursor = CGPoint(x: 100, y: 100), barrier: InputBarrier?
        let loop = Loop(), desk: Desk
        lazy var injector = WindowsInjector(engine: loop, screens: desk, system: InputSystem(send: { [unowned self] events in
            guard takes else { return false }
            calls += 1; sent += events
            return true
        }, cursor: { [unowned self] in cursor }, barrier: { [unowned self] in barrier }, layoutScan: { [unowned self] in layout[$0] }))
        var layout: [Character: UInt16] = [:]
        init(_ screens: [Screen] = [Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1600), unitsPerPoint: 1.75, isPrimary: true)]) { desk = Desk(screens) }
        func taken() -> [RawInput] { defer { sent = [] }; return sent }
    }
    private let c = InputKey(name: "KeyC", code: 0x2E), tab = InputKey(name: "Tab", code: 0x0F), control = InputKey(name: "PrimaryLeft", code: 0x1D)

    func testAKeyGetsTheModifiersNobodyHolds() throws {
        let bench = Bench()
        try bench.injector.submit([.key(c, down: true, modifiers: [.primary, .shift], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x1D, down: true), .key(scan: 0x2A, down: true), .key(scan: 0x2E, down: true)])
        XCTAssertEqual(bench.calls, 1, "in one call, so that nothing comes between")
        try bench.injector.submit([.key(c, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x2E, down: false), .key(scan: 0x2A, down: false), .key(scan: 0x1D, down: false)])
    }

    /// Ctrl+A on AZERTY is Ctrl and the key that types "a" there (QWERTY's Q); other keys stay where they are.
    func testALetterIsTheKeyThatTypesItUnderTheLayoutInFront() throws {
        let bench = Bench()
        bench.layout = ["a": 0x10]
        let a = InputKey(name: "KeyA", code: 0x1E)
        try bench.injector.submit([.key(a, down: true, modifiers: [.primary], report: .key), .key(a, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x1D, down: true), .key(scan: 0x10, down: true), .key(scan: 0x10, down: false), .key(scan: 0x1D, down: false)])
        try bench.injector.submit([.key(c, down: true, modifiers: [], report: .key), .key(c, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x2E, down: true), .key(scan: 0x2E, down: false)], "a layout without the letter: as the key table has it")
    }

    /// The application switcher: the modifier stays down, and only a step's Shift comes and goes.
    func testAHeldModifierIsNotPressedAgainOrLetGo() throws {
        let bench = Bench()
        try bench.injector.submit([.key(control, down: true, modifiers: .primary, report: .key)])
        try bench.injector.submit([.key(tab, down: true, modifiers: [.primary, .shift], report: .key), .key(tab, down: false, modifiers: .primary, report: .key)])
        try bench.injector.submit([.key(control, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x1D, down: true), .key(scan: 0x2A, down: true), .key(scan: 0x0F, down: true),
                                       .key(scan: 0x0F, down: false), .key(scan: 0x2A, down: false), .key(scan: 0x1D, down: false)])
    }

    func testReleaseAllLetsGoOfEverythingOnce() throws {
        let bench = Bench()
        try bench.injector.submit([.key(c, down: true, modifiers: .alt, report: .key), .button(.left, down: true, clicks: 1, at: bench.cursor)])
        _ = bench.taken()
        bench.takes = false
        bench.injector.releaseAll()
        bench.takes = true
        bench.injector.releaseAll()
        XCTAssertEqual(bench.taken(), [.key(scan: 0x38, down: false), .key(scan: 0x2E, down: false), .button(.left, down: false)])
        bench.injector.releaseAll()
        XCTAssertEqual(bench.taken(), [])
    }

    /// Every column of a desktop that begins left of the primary screen comes back to itself.
    func testEveryPixelIsHit() throws {
        let bench = Bench([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1600), isPrimary: true),
                           Screen(id: 2, frame: CGRect(x: -1920, y: 200, width: 1920, height: 1080))])
        for x in -1920..<2560 {
            try bench.injector.submit([.pointerMove(to: CGPoint(x: Double(x) + 0.7, y: 1599.9), delta: .zero, held: [])])
            guard case .move(let sentX, let sentY) = bench.taken()[0] else { return XCTFail() }
            XCTAssertEqual(Int(sentX) * 4480 / 65536 - 1920, x)
            XCTAssertEqual(Int(sentY) * 1600 / 65536, 1599)
        }
    }

    func testTheFractionOfASlowMoveIsKept() throws {
        let bench = Bench()
        for _ in 0..<10 {
            let at = bench.injector.pointerLocation
            try bench.injector.submit([.pointerMove(to: CGPoint(x: at.x + 0.25, y: at.y), delta: .zero, held: [])])
            bench.cursor = CGPoint(x: (at.x + 0.25).rounded(.down), y: at.y)
        }
        XCTAssertEqual(bench.injector.pointerLocation.x, 102.5)
        bench.cursor = CGPoint(x: 7, y: 8)                          // the person moved the mouse
        XCTAssertEqual(bench.injector.pointerLocation, CGPoint(x: 7, y: 8))
    }

    func testScrollingAddsUpAndIsScaled() throws {
        let bench = Bench()
        func scroll(_ dx: Double, _ dy: Double, _ mode: ScrollMode = .pixel) throws -> [RawInput] {
            try bench.injector.submit([.scroll(pixels: Vector(dx: dx, dy: dy), phase: .none, momentum: .none, at: .zero, mode: mode)])
            return bench.taken()
        }
        XCTAssertEqual(try scroll(0, 175), [.wheel(120, horizontal: false)])
        XCTAssertEqual(try scroll(0, 1), [])                        // 0.69 of a unit
        XCTAssertEqual(try scroll(0, 1), [.wheel(1, horizontal: false)])
        XCTAssertEqual(try scroll(175, 0), [.wheel(-120, horizontal: true)])
        XCTAssertEqual(try scroll(0, -2, .line), [.wheel(-240, horizontal: false)])
        // A stick held down a little to the side: Settings stands still when the two ways are mixed.
        for step in 0..<60 {
            for event in try scroll(step % 3 == 0 ? 1 : 0, -2) { if case .wheel(_, true) = event { XCTFail("sideways at step \(step)") } }
        }
    }

    func testTextGoesOutUnitByUnitAndKeysWait() throws {
        let bench = Bench()
        try bench.injector.submit([.text("a😀", down: true), .text("", down: false), .key(tab, down: true, modifiers: [], report: .key),
                                   .key(tab, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.unit(0x61, down: true), .unit(0x61, down: false)])
        bench.loop.pass(WindowsInjector.textPause)
        XCTAssertEqual(bench.taken(), [.unit(0xD83D, down: true), .unit(0xD83D, down: false)])
        bench.loop.pass(WindowsInjector.textPause)
        XCTAssertEqual(bench.taken(), [.unit(0xDE00, down: true), .unit(0xDE00, down: false)])
        bench.loop.pass(WindowsInjector.textPause)
        XCTAssertEqual(bench.taken(), [.key(scan: 0x0F, down: true), .key(scan: 0x0F, down: false)])
        XCTAssertTrue(bench.loop.items.isEmpty)
    }

    func testTextStopsWhenTheScreenIsLocked() throws {
        let bench = Bench()
        try bench.injector.submit([.key(c, down: true, modifiers: [], report: .key), .text("abc", down: true),
                                   .key(c, down: false, modifiers: [], report: .key), .key(tab, down: true, modifiers: [], report: .key)])
        _ = bench.taken()
        bench.barrier = .locked
        bench.loop.pass(1)
        XCTAssertEqual(bench.taken(), [.key(scan: 0x2E, down: false)], "only what lets go")
    }

    func testNothingButReleasesWhenTheTargetIsOutOfReach() throws {
        let bench = Bench()
        try bench.injector.submit([.key(c, down: true, modifiers: [], report: .key)])
        _ = bench.taken()
        bench.barrier = .elevatedWindow
        XCTAssertThrowsError(try bench.injector.submit([.pointerMove(to: .zero, delta: .zero, held: [])])) {
            XCTAssertEqual($0 as? InjectionRefusal, .unreachable("elevatedWindow"))
        }
        try bench.injector.submit([.key(c, down: false, modifiers: [], report: .key)])
        XCTAssertEqual(bench.taken(), [.key(scan: 0x2E, down: false)])
        bench.loop.pass(1)
        XCTAssertEqual(bench.taken(), [], "still in front")
        // The system took that release and did nothing with it; it goes again once it can arrive.
        bench.barrier = nil
        bench.loop.pass(1)
        XCTAssertEqual(bench.taken(), [.key(scan: 0x2E, down: false)])
        XCTAssertTrue(bench.loop.items.isEmpty)
    }

    func testAFailureIsSaid() {
        let bench = Bench()
        bench.takes = false
        XCTAssertThrowsError(try bench.injector.submit([.key(c, down: true, modifiers: [], report: .key)])) {
            XCTAssertEqual($0 as? InjectionRefusal, .failed("SendInput"))
        }
        bench.takes = true
        bench.injector.releaseAll()
        XCTAssertEqual(bench.taken(), [], "what never went down is not held")
    }

    /// The watchdog knows of a key before it is down and until it is up.
    func testWhatIsHeldIsWrittenDownFirst() throws {
        var log: [String] = [], takes = true
        let system = InputSystem(send: { events in if takes { log.append("send \(events.count)") }; return takes }, cursor: { nil }, barrier: { nil },
                                 hold: { log.append("hold \(InputSystem.held($0)!)") }, settle: { log.append("settle \(InputSystem.held($0)!)") })
        let injector = WindowsInjector(engine: Loop(), screens: Desk([]), system: system)
        try injector.submit([.key(c, down: true, modifiers: .shift, report: .key), .key(c, down: false, modifiers: [], report: .key), .text("a", down: true)])
        XCTAssertEqual(log, ["hold \(0x1002A)", "hold \(0x1002E)", "send 2", "send 2", "settle \(0x1002E)", "settle \(0x1002A)", "send 2"])
        log = []; takes = false
        XCTAssertThrowsError(try injector.submit([.button(.middle, down: true, clicks: 0, at: .zero)]))
        XCTAssertEqual(log, ["hold \(0x20002)", "settle \(0x20002)"])
    }

    func testTheWatchdogIsThisProgram() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: WindowsKeyWatch.ownProgram), WindowsKeyWatch.ownProgram)
    }

    /// The real watchdog, on a process that stands for the App. Presses F24: DSC_INPUT=1, see testOnThisMachine.
    func testTheWatchdogLetsGoWhenTheProcessIsKilled() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_INPUT"] == "1", "presses keys")
        try XCTSkipIf(ds5Locked(), "locked")
        let program = Bundle(for: Self.self).bundleURL.appendingPathComponent("ds-control-windows.exe").path
        try XCTSkipUnless(FileManager.default.fileExists(atPath: program), "not built: \(program)")
        func down(_ key: Int32) -> Bool { GetAsyncKeyState(key) < 0 }
        func wait(_ seconds: Double, _ until: () -> Bool) -> Double? {
            let began = Date()
            while Date().timeIntervalSince(began) < seconds { if until() { return Date().timeIntervalSince(began) * 1000 }; Sleep(1) }
            return nil
        }
        for round in 1...5 {
            let engine = Loop()
            let watch = try XCTUnwrap(WindowsKeyWatch(engine: engine, program: program))
            let app = Process()
            app.executableURL = URL(fileURLWithPath: "C:/Windows/System32/PING.EXE")
            app.arguments = ["-n", "60", "127.0.0.1"]
            app.standardOutput = FileHandle.nullDevice
            try app.run()
            let dog = try XCTUnwrap(watch.startDog(process: DWORD(app.processIdentifier)))
            defer { if app.isRunning { app.terminate() }; CloseHandle(dog) }
            Sleep(500)
            let system = InputSystem.live(locked: { false })
            let f24 = RawInput.key(scan: 0x76, down: true), shift = RawInput.key(scan: 0x2A, down: true)
            defer { _ = system.send([.key(scan: 0x76, down: false), .key(scan: 0x2A, down: false)]) }
            for key in [shift, f24] { watch.hold(InputSystem.held(key)!) }
            XCTAssertTrue(system.send([shift, f24]))
            XCTAssertNotNil(wait(1) { down(VK_F24) && down(VK_LSHIFT) })
            if round == 5 {
                // The engine stands still: this loop's time never passes, so nothing beats.
                let after = wait(2) { !down(VK_F24) && !down(VK_LSHIFT) }
                print("watchdog, stuck: let go after \(after.map { Int($0) } ?? -1) ms")
                XCTAssertGreaterThan(try XCTUnwrap(after), 200)
                XCTAssertTrue(app.isRunning)
            } else {
                app.terminate()
                let after = wait(2) { !down(VK_F24) && !down(VK_LSHIFT) }
                print("watchdog, killed: let go after \(after.map { Int($0) } ?? -1) ms")
                XCTAssertNotNil(after)
                XCTAssertEqual(WaitForSingleObject(dog, 2000), WAIT_OBJECT_0, "and it ends")
            }
        }
    }

    func testTheScreensOfThisMachine() throws {
        let screens = WindowsScreens.now()
        try XCTSkipIf(screens.isEmpty, "no screen")
        XCTAssertEqual(screens.filter(\.isPrimary).count, 1)
        XCTAssertTrue(screens[0].isPrimary)
        XCTAssertEqual(screens[0].frame.origin, .zero)
        XCTAssertEqual(Set(screens.map(\.id)).count, screens.count)
        for screen in screens {
            XCTAssertTrue(screen.frame.contains(screen.visibleFrame))
            XCTAssertTrue((1...5).contains(screen.unitsPerPoint))
        }
        print("screens: \(screens)")
    }

    /// Moves this machine's pointer for a moment and puts it back, and presses F24, which nothing uses:
    /// DSC_INPUT=1 swift test --filter testOnThisMachine. Not while somebody works on it.
    func testOnThisMachine() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DSC_INPUT"] == "1", "moves the pointer")
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        let desk = Desk(WindowsScreens.now()), system = InputSystem.live(locked: { ds5Locked() })
        if let barrier = system.barrier() { throw XCTSkip("out of reach: \(barrier)") }
        let injector = WindowsInjector(engine: Loop(), screens: desk, system: system), before = injector.pointerLocation
        defer { try? injector.submit([.warp(to: before)]) }
        let frame = desk.all[0].frame
        var missed = 0, count = 0
        for x in stride(from: 1.0, to: Double(frame.width) - 1, by: 7) {
            let to = CGPoint(x: x, y: (x * 0.6).rounded(.down))
            try injector.submit([.pointerMove(to: to, delta: .zero, held: [])])
            count += 1
            if system.cursor() != to { missed += 1 }
        }
        print("pointer: \(count) moves, \(missed) missed")
        XCTAssertEqual(missed, 0)
        let f24 = InputKey(name: "F24", code: 0x76)
        func down(_ key: Int32) -> Bool { GetAsyncKeyState(key) < 0 }
        try injector.submit([.key(f24, down: true, modifiers: .shift, report: .key)])
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertTrue(down(VK_F24)); XCTAssertTrue(down(VK_LSHIFT))
        injector.releaseAll()
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertFalse(down(VK_F24)); XCTAssertFalse(down(VK_LSHIFT))
    }
}

func ds5Locked() -> Bool { WindowsSession.lockedNow }
