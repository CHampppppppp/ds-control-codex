// The local channel between the application and its own tools, without a system behind it: whoever connects is another end in
// this process.
import Foundation
import PAL

/// A `LocalSocketServer` that listens in memory. `connect` is what a tool does.
final class MemoryChannel: LocalSocketServer, @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [String: Listener] = [:]

    func listen(_ address: String, seconds: Int) throws -> LocalListener {
        lock.lock(); defer { lock.unlock() }
        if let open = listeners[address], !open.closed { throw LocalAddressTaken() }
        let listener = Listener(seconds: seconds)
        listeners[address] = listener
        return listener
    }
    /// The tool's end of a new connection; nil when nobody listens there. Its reads wait at most `seconds`.
    func connect(_ address: String, seconds: Double) -> LocalConnection? {
        lock.lock(); let listener = listeners[address]; lock.unlock()
        guard let listener, !listener.closed else { return nil }
        let there = Pipe(), back = Pipe()
        guard listener.offer(End(reads: there, writes: back, seconds: listener.seconds)) else { return nil }
        return End(reads: back, writes: there, seconds: seconds)
    }

    private final class Listener: LocalListener {
        let seconds: Double
        private let state = NSCondition()
        private var waiting: [End] = [], over = false
        init(seconds: Int) { self.seconds = Double(seconds) }
        var closed: Bool { state.lock(); defer { state.unlock() }; return over }
        func offer(_ end: End) -> Bool {
            state.lock(); defer { state.unlock() }
            guard !over else { return false }
            waiting.append(end); state.broadcast(); return true
        }
        func accept() -> LocalConnection? {
            state.lock(); defer { state.unlock() }
            while waiting.isEmpty, !over { state.wait() }
            return over ? nil : waiting.removeFirst()
        }
        func close() { state.lock(); over = true; state.broadcast(); state.unlock() }
    }

    /// Bytes one way.
    private final class Pipe {
        private let state = NSCondition()
        private var bytes = Data(), over = false
        func write(_ data: Data) -> Bool {
            state.lock(); defer { state.unlock() }
            guard !over else { return false }
            bytes.append(data); state.broadcast(); return true
        }
        /// What was written before the end closed can still be read.
        func read(most: Int, seconds: Double) -> LocalRead {
            state.lock(); defer { state.unlock() }
            let end = Date(timeIntervalSinceNow: seconds)
            while bytes.isEmpty, !over {
                if seconds > 0 { if !state.wait(until: end) { return .timedOut } } else { state.wait() }
            }
            guard !bytes.isEmpty else { return .ended }
            let next = Data(bytes.prefix(most)); bytes = Data(bytes.dropFirst(most))
            return .bytes(next)
        }
        func close() { state.lock(); over = true; state.broadcast(); state.unlock() }
    }

    private final class End: LocalConnection {
        private let reads: Pipe, writes: Pipe, seconds: Double
        init(reads: Pipe, writes: Pipe, seconds: Double) { self.reads = reads; self.writes = writes; self.seconds = seconds }
        func write(_ data: Data) -> Bool { writes.write(data) }
        func read(most: Int) -> LocalRead { reads.read(most: most, seconds: seconds) }
        func close() { reads.close(); writes.close() }
    }
}
