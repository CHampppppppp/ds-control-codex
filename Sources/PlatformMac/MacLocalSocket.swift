// The macOS half of PAL's LocalSocketClient: the Unix-domain socket dsctl opened itself before XP-103
// (Sources/dsctl/main.swift, `ask`), moved here unchanged.
//
import Darwin
import Foundation
import PAL

public struct MacLocalSocket: LocalSocketClient {
    public init() {}

    public func connect(_ path: String, seconds: Int) -> LocalConnection? { try? open(path, seconds: seconds).get() }
    public func isKept(from path: String) -> Bool {
        guard case .failure(let failure) = open(path, seconds: 1) else { return false }
        return failure.code == EPERM || failure.code == EACCES
    }

    private func open(_ path: String, seconds: Int) -> Result<Connection, MacLocalSocketServer.Failure> {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.init(code: errno)) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { Darwin.close(fd); return .failure(.init(code: ENAMETOOLONG)) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes + [0]) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { let code = errno; Darwin.close(fd); return .failure(.init(code: code)) }
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return .success(Connection(fd))
    }

    /// A connection already accepted; its time limits are the caller's. It closes `fd`.
    public static func connection(_ fd: Int32) -> any LocalConnection { Connection(fd) }

    static func peer(_ fd: Int32) -> Int32? {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : nil
    }

    /// A process that writes to a socket the other end closed is not stopped by the signal; the write fails instead.
    public static func ignoreBrokenPipes() { signal(SIGPIPE, SIG_IGN) }
    /// XP-114: the process that started this one.
    public static func parentProcessID() -> Int32? { getppid() }

    final class Connection: LocalConnection {
        private var fd: Int32
        /// A write after the other end has gone fails, and does not stop the process with SIGPIPE. The system refuses to set
        /// this once the other end has gone: what it sent can still be read, and nothing is written.
        private let writable: Bool
        init(_ fd: Int32) {
            self.fd = fd
            var on: Int32 = 1
            writable = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
        }
        deinit { close() }
        var peerProcess: Int32? { MacLocalSocket.peer(fd) }

        func write(_ data: Data) -> Bool {
            guard writable else { return false }
            return data.withUnsafeBytes { raw -> Bool in
                var offset = 0
                while offset < raw.count {
                    let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if written < 0, errno == EINTR { continue }
                    if written <= 0 { return false }
                    offset += written
                }
                return true
            }
        }
        func read(most: Int) -> LocalRead {
            var chunk = [UInt8](repeating: 0, count: most)
            while true {
                let count = Darwin.read(fd, &chunk, chunk.count)
                if count < 0, errno == EINTR { continue }
                if count < 0, errno == EAGAIN || errno == EWOULDBLOCK { return .timedOut }
                if count <= 0 { return .ended }
                return .bytes(Data(chunk[0..<count]))
            }
        }
        func close() {
            guard fd >= 0 else { return }
            Darwin.close(fd)
            fd = -1
        }
    }
}

/// XP-114: the listening end, as ToolService.start did it (Sources/ds-pad): the folder made private, a stale socket
/// file removed, the socket readable and writable by this user only, and a peer of another user turned away. A socket
/// someone still answers on is not taken over.
///
public struct MacLocalSocketServer: LocalSocketServer {
    private let owner: uid_t
    /// `owner`: whose programs may connect (a test names another user).
    public init(owner: uid_t = getuid()) { self.owner = owner }
    public struct Failure: Error, CustomStringConvertible {
        public let code: Int32
        public var description: String { String(cString: strerror(code)) + " (\(code))" }
    }

    public func listen(_ address: String, seconds: Int) throws -> LocalListener {
        if let live = MacLocalSocket().connect(address, seconds: 1) { live.close(); throw LocalAddressTaken() }
        let folder = (address as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: folder) {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        unlink(address)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(code: errno) }
        var socketAddress = sockaddr_un()
        socketAddress.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(address.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: socketAddress.sun_path) else { Darwin.close(fd); throw Failure(code: ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &socketAddress.sun_path) { $0.copyBytes(from: bytes + [0]) }
        let bound = withUnsafePointer(to: &socketAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(address, 0o600) == 0, Darwin.listen(fd, 8) == 0 else {
            let code = errno; Darwin.close(fd); throw Failure(code: code)
        }
        return Listener(fd: fd, path: address, seconds: seconds, owner: owner)
    }

    final class Listener: LocalListener {
        private var fd: Int32
        private let path: String, seconds: Int, owner: uid_t, lock = NSLock()
        var refused: ((Int32?) -> Void)?
        init(fd: Int32, path: String, seconds: Int, owner: uid_t) { self.fd = fd; self.path = path; self.seconds = seconds; self.owner = owner }
        deinit { close() }

        func accept() -> LocalConnection? {
            while true {
                lock.lock(); let listening = fd; lock.unlock()
                guard listening >= 0 else { return nil }
                let client = Darwin.accept(listening, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    // Out of file descriptors or memory for now: the caller waits, and listening goes on.
                    if [EMFILE, ENFILE, ENOBUFS, ENOMEM].contains(errno) { usleep(100_000); continue }
                    return nil
                }
                var uid: uid_t = 0, gid: gid_t = 0
                guard getpeereid(client, &uid, &gid) == 0, uid == owner else {
                    let process = MacLocalSocket.peer(client)
                    Darwin.close(client); refused?(process); continue
                }
                var timeout = timeval(tv_sec: seconds, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                return MacLocalSocket.Connection(client)
            }
        }
        func close() {
            lock.lock(); defer { lock.unlock() }
            guard fd >= 0 else { return }
            // While it still listens, so a program that starts just now does not lose its own file to this.
            unlink(path)
            // shutdown wakes an accept waiting in another thread; close alone may not.
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }
}
