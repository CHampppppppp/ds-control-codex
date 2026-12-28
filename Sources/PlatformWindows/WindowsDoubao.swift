// XP-310: dictation through the Doubao input method's own interface. Doubao skips held keys that carry the injected
// flag, so DS Control cannot start its dictation with a key; its installed rpc.dll can.
// Hold to talk only: start on press, stop on release (the maintainer wants no discard gesture).
//
// Doubao updates itself and the interface is private, so nothing is pinned to a version: before each start the state
// must answer as a state (idle), and what does not answer so is reported, never retried blindly.
import CWinShim
import Foundation

public final class WindowsDoubao: @unchecked Sendable {
    public enum Message: Int32 { case state = 0x3EE, start = 0x3EF, stop = 0x3F0, showWave = 0x3F4 }
    public enum Failure: Error, Equatable { case notInstalled, cannotLoad(UInt32), notAState(Int32), busy(Int32), refused(Int32) }

    /// The newest installed version that has the library: `…\DoubaoIME\versions\v1.2.3.4\rpc.dll`.
    public static func installed(programFiles: String = ProcessInfo.processInfo.environment["ProgramFiles"] ?? "C:\\Program Files")
        -> (version: String, library: String)? {
        let root = programFiles + "\\DoubaoIME\\versions"
        let numbers = { (name: String) in name.dropFirst().split(separator: ".").compactMap { Int($0) } }
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
            .filter { $0.hasPrefix("v") && FileManager.default.fileExists(atPath: root + "\\" + $0 + "\\rpc.dll") }
            .sorted { numbers($0).lexicographicallyPrecedes(numbers($1)) }
        return versions.last.map { ($0, root + "\\" + $0 + "\\rpc.dll") }
    }

    /// The pipe calls block; one thread of their own, which the library keeps its client on.
    private let queue = DispatchQueue(label: "ds-control.doubao")
    private let send: (Message, Int32) -> Int32
    private let open: () -> Failure?
    public private(set) var version: String?
    /// This program started the dictation that is running: only then does a release stop it.
    private var ours = false

    public convenience init?() {
        guard let found = Self.installed() else { return nil }
        self.init(version: found.version, open: {
            var error: UInt32 = 0
            return ds5_doubao_open(Array(found.library.utf16) + [0], &error) == 1 ? nil : .cannotLoad(error)
        }, send: { ds5_doubao_send($0.rawValue, $1, 0) })
    }
    init(version: String?, open: @escaping () -> Failure?, send: @escaping (Message, Int32) -> Int32) {
        self.version = version; self.open = open; self.send = send
    }

    /// 0 idle; bit 0 while it records. An answer that is not a state (an error, or a version that changed the
    /// interface) is a failure.
    public func state() -> Result<Int32, Failure> {
        queue.sync {
            if let failure = open() { return .failure(failure) }
            let answer = send(.state, 0)
            return answer >= 0 && answer < 0x1234_0000 ? .success(answer) : .failure(.notAState(answer))
        }
    }

    /// Starts dictation when Doubao is idle; `done` (on the queue) with nil or why not.
    public func start(_ done: @escaping (Failure?) -> Void = { _ in }) {
        queue.async { [self] in
            if let failure = open() { return done(failure) }
            let now = send(.state, 0)
            guard now >= 0, now < 0x1234_0000 else { return done(.notAState(now)) }
            guard now == 0 else { return done(.busy(now)) }
            let started = send(.start, 1)
            guard started == 0 else { return done(.refused(started)) }
            ours = true
            _ = send(.showWave, 0)
            done(nil)
        }
    }

    /// Stops it: Doubao writes what it heard into the field in front, then goes idle by itself.
    public func stop(_ done: @escaping (Failure?) -> Void = { _ in }) {
        queue.async { [self] in
            guard ours else { return done(nil) }
            ours = false
            if let failure = open() { return done(failure) }
            let stopped = send(.stop, 0)
            done(stopped == 0 ? nil : .refused(stopped))
        }
    }
}
