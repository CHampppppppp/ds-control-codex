// Nothing stays pressed when DS Control is gone (XP-205). Windows does not let go of a
// dead process's keys, so what is held is written into shared memory before it goes down, and a second, very small
// process lets go of it: when this one ends, however it ends, and when its engine stands still. A crash is quicker
// than that: this process lets go itself, before the crash report is written, which takes up to a second and a half.
//
// Both processes killed at the same moment is the one case nobody covers.
import CWinShim
import Foundation
import PAL
import WinSDK

public final class WindowsKeyWatch: @unchecked Sendable {
    /// In `dwExtraInfo` of the watchdog's releases; anything watching the person's input leaves these out too.
    public static let mark: UInt = 0x4453_5744                       // "DSWD"
    private static let argument = "--watch-keys"
    /// The engine beats this often while something is held, and is taken for stuck after that long without.
    private static let beatEvery = 0.05, staleMilliseconds: UInt32 = 300

    private let keys: UnsafeMutableRawPointer, name: String, engine: any EngineLoop, program: String
    private let stopping = CreateEventW(nil, true, false, nil)
    private var beating: Cancellation?                               // engine only

    /// `program`: what to start as the watchdog; it has to call `watchIfAsked` first thing. nil for this program itself.
    public init?(engine: any EngineLoop, program: String? = nil) {
        let name = "Local\\DSControl.Keys.\(GetCurrentProcessId()).\(UInt32.random(in: 0 ... .max))"
        guard let keys = Self.open(name) else { return nil }
        self.keys = keys; self.name = name; self.engine = engine
        self.program = program ?? Self.ownProgram
    }
    private static func open(_ name: String) -> UnsafeMutableRawPointer? { wide(name).withUnsafeBufferPointer { ds5_keys_open($0.baseAddress) } }
    static var ownProgram: String {
        var path = [WCHAR](repeating: 0, count: 32768)
        // In two steps: in one, Swift reads the array before the call has filled it.
        let length = GetModuleFileNameW(nil, &path, DWORD(path.count))
        return String(decoding: path.prefix(Int(length)), as: UTF16.self)
    }

    /// Starts the watchdog, and another whenever it ends. `crashes`: also lets go when this process crashes.
    public func start(crashes: Bool = true) {
        if crashes { ds5_keys_release_on_crash(keys, UInt64(Self.mark)) }
        let thread = Thread { [self] in
            var pause: DWORD = 50
            while true {
                let began = GetTickCount64()
                let dog = startDog(process: GetCurrentProcessId())
                if dog == nil { print("⚠️ 看门狗没有启动：\(GetLastError())") }
                if let dog {
                    let handles: [HANDLE?] = [stopping, dog]
                    let ended = handles.withUnsafeBufferPointer { WaitForMultipleObjects(2, $0.baseAddress, false, INFINITE) }
                    CloseHandle(dog)
                    if ended == WAIT_OBJECT_0 { return }
                }
                // One that cannot stay is not started over and over.
                pause = GetTickCount64() - began > 10_000 ? 50 : min(pause * 2, 10_000)
                if WaitForSingleObject(stopping, pause) == WAIT_OBJECT_0 { return }
            }
        }
        thread.name = "ds-control.keys"
        thread.start()
    }
    /// No new watchdog from here on. The one there is ends with this process.
    public func stop() { SetEvent(stopping) }

    func startDog(process: DWORD) -> HANDLE? {
        var command = wide("\"\(program)\" \(Self.argument) \(name) \(process)")
        var startup = STARTUPINFOW(), started = PROCESS_INFORMATION()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        guard CreateProcessW(nil, &command, nil, nil, false, DWORD(CREATE_NO_WINDOW), nil, nil, &startup, &started) else { return nil }
        CloseHandle(started.hThread)
        return started.hProcess
    }

    /// The first thing a program does: when it was started as the watchdog, it is that and nothing else, and ends here.
    public static func watchIfAsked(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count == 4, arguments[1] == argument else { return }
        guard let process = UInt32(arguments[3]), let keys = open(arguments[2]) else { exit(2) }
        // Letting go is all it does, and that must not wait for a busy machine.
        SetPriorityClass(GetCurrentProcess(), DWORD(HIGH_PRIORITY_CLASS))
        exit(ds5_keys_watch(keys, process, staleMilliseconds, UInt64(mark)))
    }

    // MARK: The engine's side

    /// Before it goes down.
    func hold(_ held: UInt32) {
        _ = ds5_keys_hold(keys, held)
        if beating == nil { beating = engine.schedule(after: Self.beatEvery, repeating: Self.beatEvery) { [keys] in ds5_keys_beat(keys) } }
    }
    /// After it came up.
    func settle(_ held: UInt32) {
        ds5_keys_settle(keys, held)
        if ds5_keys_count(keys) == 0 { beating?.cancel(); beating = nil }
    }
}
