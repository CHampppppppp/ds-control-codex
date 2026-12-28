// LocalIPC on Windows (XP-114, design.md §3.6): named pipes in place of the Unix sockets the macOS side uses.
//
// - The pipe's name comes from the address both ends already know (a socket path): `\\.\pipe\ds-control-` and the
//   first 32 hex digits of its SHA-256, so two addresses never share a pipe and no path character reaches the name.
// - The listener's pipe admits only the user running it (a DACL with that user's SID and nothing else), claims the
//   name with FILE_FLAG_FIRST_PIPE_INSTANCE (a second listener, or another process squatting the name first, fails
//   instead of sharing it) and refuses clients from other machines (PIPE_REJECT_REMOTE_CLIENTS).
// - Reads and writes are overlapped, so each waits at most the connection's time limit, as SO_RCVTIMEO does on macOS.
//
// PlatformWindows does not exist yet; this lives in PlatformHost's Windows folder until it does (XP-110 and on).
import DSBase
import Foundation
import PAL
import WinSDK

enum LocalPipe {
    static func name(for address: String) -> String {
        #"\\.\pipe\ds-control-"# + String(SHA256.hex(Array(address.utf8)).prefix(32))
    }
    static func milliseconds(_ seconds: Int) -> DWORD { seconds <= 0 ? INFINITE : DWORD(min(seconds, 86_400) * 1000) }

    // Constants Swift does not import from the headers' macros.
    static let firstInstance: DWORD = 0x0008_0000        // FILE_FLAG_FIRST_PIPE_INSTANCE
    static let rejectRemote: DWORD = 0x0000_0008         // PIPE_REJECT_REMOTE_CLIENTS
    static let pipeConnected: DWORD = 535                // ERROR_PIPE_CONNECTED
    static let ioPending: DWORD = 997                    // ERROR_IO_PENDING
    static let pipeBusy: DWORD = 231                     // ERROR_PIPE_BUSY
    static let operationAborted: DWORD = 995             // ERROR_OPERATION_ABORTED

    /// `D:P(A;;GA;;;<this user's SID>)`: full access for the user running this, nobody else, nothing inherited.
    static func currentUserOnly() -> PSECURITY_DESCRIPTOR? {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var size: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &size)
        guard size > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
        defer { buffer.deallocate() }
        guard GetTokenInformation(token, TokenUser, buffer, size, &size) else { return nil }
        let user = buffer.assumingMemoryBound(to: TOKEN_USER.self).pointee
        var text: LPWSTR?
        guard ConvertSidToStringSidW(user.User.Sid, &text), let text else { return nil }
        defer { LocalFree(text) }
        let sid = String(decoding: UnsafeBufferPointer(start: text, count: wcslen(text)), as: UTF16.self)
        var descriptor: PSECURITY_DESCRIPTOR?
        let made = "D:P(A;;GA;;;\(sid))".withCString(encodedAs: UTF16.self) {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }
        return made ? descriptor : nil
    }

    /// Waits for an overlapped call that returned "pending"; false (the call cancelled) when `limit` passes first.
    static func finish(_ handle: HANDLE, _ overlapped: inout OVERLAPPED, _ event: HANDLE, limit: DWORD, done: inout DWORD) -> Bool {
        if WaitForSingleObject(event, limit) != WAIT_OBJECT_0 {
            CancelIoEx(handle, &overlapped)
            _ = GetOverlappedResult(handle, &overlapped, &done, true)
            return false
        }
        return GetOverlappedResult(handle, &overlapped, &done, false)
    }

    final class Connection: LocalConnection {
        private var handle: HANDLE?
        /// A read and a write may wait at the same time (two threads, as the browser host does): each has its own event,
        /// or one finishing would wake the other's wait with its call still pending.
        private let limit: DWORD, readEvent: HANDLE, writeEvent: HANDLE, lock = NSLock(), writing = NSLock()
        /// A listener's end is disconnected before it is closed; a client's is only closed.
        private let serverEnd: Bool

        init(_ handle: HANDLE, seconds: Int, serverEnd: Bool) {
            self.handle = handle; limit = LocalPipe.milliseconds(seconds); self.serverEnd = serverEnd
            readEvent = CreateEventW(nil, true, false, nil); writeEvent = CreateEventW(nil, true, false, nil)
        }
        deinit { close(); CloseHandle(readEvent); CloseHandle(writeEvent) }
        var peerProcess: Int32? {
            var process: ULONG = 0
            guard serverEnd, let handle, GetNamedPipeClientProcessId(handle, &process) else { return nil }
            return Int32(bitPattern: process)
        }

        func write(_ data: Data) -> Bool {
            guard let handle else { return false }
            writing.lock(); defer { writing.unlock() }
            let event = writeEvent
            return data.withUnsafeBytes { raw -> Bool in
                var offset = 0
                while offset < raw.count {
                    var overlapped = OVERLAPPED(); overlapped.hEvent = event; ResetEvent(event)
                    var done: DWORD = 0
                    let chunk = DWORD(min(raw.count - offset, 65536))
                    if !WriteFile(handle, raw.baseAddress! + offset, chunk, &done, &overlapped) {
                        guard GetLastError() == LocalPipe.ioPending,
                              LocalPipe.finish(handle, &overlapped, event, limit: limit, done: &done) else { return false }
                    }
                    guard done > 0 else { return false }
                    offset += Int(done)
                }
                return true
            }
        }
        func read(most: Int) -> LocalRead {
            guard let handle, most > 0 else { return .ended }
            var chunk = [UInt8](repeating: 0, count: most)
            let event = readEvent
            var overlapped = OVERLAPPED(); overlapped.hEvent = event; ResetEvent(event)
            var done: DWORD = 0
            if !ReadFile(handle, &chunk, DWORD(most), &done, &overlapped) {
                guard GetLastError() == LocalPipe.ioPending else { return .ended }
                if WaitForSingleObject(event, limit) != WAIT_OBJECT_0 {
                    CancelIoEx(handle, &overlapped)
                    // The read may have finished while it was being cancelled: then its bytes count.
                    if GetOverlappedResult(handle, &overlapped, &done, true), done > 0 { return .bytes(Data(chunk[0..<Int(done)])) }
                    return .timedOut
                }
                guard GetOverlappedResult(handle, &overlapped, &done, false) else { return .ended }
            }
            return done == 0 ? .ended : .bytes(Data(chunk[0..<Int(done)]))
        }
        func close() {
            lock.lock(); defer { lock.unlock() }
            guard let handle else { return }
            if serverEnd { FlushFileBuffers(handle); DisconnectNamedPipe(handle) }
            CloseHandle(handle)
            self.handle = nil
        }
    }
}

struct PipeClient: LocalSocketClient {
    func isKept(from path: String) -> Bool {
        LocalPipe.name(for: path).withCString(encodedAs: UTF16.self) { wide in
            let handle = CreateFileW(wide, DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), 0, nil)
            if let handle, handle != INVALID_HANDLE_VALUE { CloseHandle(handle); return false }
            return GetLastError() == DWORD(ERROR_ACCESS_DENIED)
        }
    }
    func connect(_ path: String, seconds: Int) -> LocalConnection? {
        let name = LocalPipe.name(for: path)
        return name.withCString(encodedAs: UTF16.self) { wide -> LocalConnection? in
            for attempt in 0..<2 {
                let handle = CreateFileW(wide, DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING),
                                         DWORD(FILE_FLAG_OVERLAPPED), nil)
                if let handle, handle != INVALID_HANDLE_VALUE {
                    return LocalPipe.Connection(handle, seconds: seconds, serverEnd: false)
                }
                // Every instance is taken: wait for one once, as long as a read may wait.
                guard attempt == 0, GetLastError() == LocalPipe.pipeBusy,
                      WaitNamedPipeW(wide, seconds <= 0 ? 5000 : LocalPipe.milliseconds(seconds)) else { return nil }
            }
            return nil
        }
    }
}

struct PipeServer: LocalSocketServer {

    func listen(_ address: String, seconds: Int) throws -> LocalListener {
        guard let listener = Listener(name: LocalPipe.name(for: address), seconds: seconds) else { throw LocalAddressTaken() }
        return listener
    }

    final class Listener: LocalListener {
        private let name: String, seconds: Int, descriptor: PSECURITY_DESCRIPTOR
        private let lock = NSLock()
        private var waiting: HANDLE?, closed = false, accepting = false
        private let event: HANDLE

        init?(name: String, seconds: Int) {
            guard let descriptor = LocalPipe.currentUserOnly() else { return nil }
            self.name = name; self.seconds = seconds; self.descriptor = descriptor
            event = CreateEventW(nil, true, false, nil)
            // On failure deinit still runs (every property is set by now) and frees the descriptor and the event.
            guard let first = instance(first: true) else { return nil }
            waiting = first
        }
        deinit { close(); LocalFree(descriptor); CloseHandle(event) }

        private func instance(first: Bool) -> HANDLE? {
            var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
                                                 lpSecurityDescriptor: descriptor, bInheritHandle: false)
            let open = DWORD(PIPE_ACCESS_DUPLEX) | DWORD(FILE_FLAG_OVERLAPPED) | (first ? LocalPipe.firstInstance : 0)
            let mode = DWORD(PIPE_TYPE_BYTE) | DWORD(PIPE_READMODE_BYTE) | DWORD(PIPE_WAIT) | LocalPipe.rejectRemote
            let handle = name.withCString(encodedAs: UTF16.self) {
                CreateNamedPipeW($0, open, mode, DWORD(PIPE_UNLIMITED_INSTANCES), 65536, 65536, 0, &attributes)
            }
            guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
            return handle
        }

        func accept() -> LocalConnection? {
            while true {
                lock.lock()
                guard !closed else { lock.unlock(); return nil }
                // Out of handles or memory for now: listening goes on.
                guard let pipe = waiting ?? instance(first: false) else { lock.unlock(); Sleep(100); continue }
                waiting = pipe; accepting = true
                lock.unlock()
                var overlapped = OVERLAPPED(); overlapped.hEvent = event; ResetEvent(event)
                var connected = ConnectNamedPipe(pipe, &overlapped)
                if !connected {
                    switch GetLastError() {
                    case LocalPipe.pipeConnected: connected = true
                    case LocalPipe.ioPending:
                        // Ends when a client connects, or when `close` cancels it; either way the overlapped call is over.
                        var done: DWORD = 0
                        _ = WaitForSingleObject(event, INFINITE)
                        connected = GetOverlappedResult(pipe, &overlapped, &done, true)
                    default: connected = false
                    }
                }
                lock.lock()
                accepting = false
                waiting = nil
                if connected, !closed { lock.unlock(); return LocalPipe.Connection(pipe, seconds: seconds, serverEnd: true) }
                let stop = closed
                lock.unlock()
                DisconnectNamedPipe(pipe); CloseHandle(pipe)
                if stop { return nil }
            }
        }

        func close() {
            lock.lock()
            guard !closed else { lock.unlock(); return }
            closed = true
            let pipe = waiting, busy = accepting
            if !busy, let pipe { CloseHandle(pipe); waiting = nil }
            lock.unlock()
            guard busy, let pipe else { return }
            // The accepting thread owns the pipe and closes it. Cancel its wait, and connect once in case the wait has
            // not started yet (a cancel then would find nothing to cancel).
            CancelIoEx(pipe, nil)
            name.withCString(encodedAs: UTF16.self) { wide in
                if let poke = CreateFileW(wide, DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), 0, nil),
                   poke != INVALID_HANDLE_VALUE { CloseHandle(poke) }
            }
        }
    }
}
