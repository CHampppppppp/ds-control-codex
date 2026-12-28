import Foundation
import Darwin

/// Real OS boundary, also used for deterministic read races and inaccessible UID/error tests.
struct AgentFileIO {
    var read: (Int32, Int) -> Data?
    var inspect: (Int32) -> stat?
    static var live: Self {
        .init(read: { fd, limit in
            var buffer = [UInt8](repeating: 0, count: limit)
            let count = Darwin.read(fd, &buffer, limit)
            guard count >= 0 else { return nil }; return Data(buffer.prefix(count))
        }, inspect: { fd in
            var value = stat(); guard fstat(fd, &value) == 0 else { return nil }; return value
        })
    }
}

/// Samples a current-user-only, flat JSON file. Never follows links or retains unbounded input.
final class AgentStatusInput {
    private enum Snapshot { case stable(Data), ignore, fault(String) }
    private let directory: String, fd: Int32, identity: stat, io: AgentFileIO
    private let scheduler: ConnectionScheduler, tasks: ConnectionTasks
    private let notice: (String) -> Void, receive: (Data) -> Void, unavailable: () -> Void, tick: () -> Void
    private var previous = Data(), running = false, polling = false
    private var error: String?, errorAt = -Double.infinity, lastTime: Double

    static func directory(arguments: [String]) throws -> String? {
        let indices = arguments.indices.filter { arguments[$0] == "--agent-status-dir" }
        guard !indices.isEmpty else { return nil }
        guard indices.count == 1, let index = indices.first, index + 1 < arguments.count else {
            throw HapticError(L10n.t("app.agentStatusInput.argument.error"))
        }
        let path = arguments[index + 1]
        guard path.hasPrefix("/"), !path.contains("\0") else { throw HapticError(L10n.t("app.agentStatusInput.absolutePath.error")) }
        return path
    }
    private static func validDirectory(_ s: stat, final: Bool) -> Bool {
        guard s.st_mode & S_IFMT == S_IFDIR else { return false }
        if final { return s.st_uid == geteuid() && s.st_mode & 0o7777 == 0o700 }
        return (s.st_uid == 0 || s.st_uid == geteuid()) && s.st_mode & 0o022 == 0
    }
    private static func openDirectory(_ path: String, create: Bool, io: AgentFileIO) throws -> Int32 {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard path.hasPrefix("/"), !path.contains("\0"), !parts.isEmpty,
              !parts.contains("."), !parts.contains("..") else { throw HapticError(L10n.t("app.agentStatusInput.path.error")) }
        // Search permission is sufficient for traversal; don't require listing ancestor directories.
        let flags = O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var current = open("/", flags)
        guard current >= 0 else { throw HapticError(L10n.t("app.agentStatusInput.root.error")) }
        do {
            guard let root = io.inspect(current), validDirectory(root, final: false) else { throw HapticError(L10n.t("app.agentStatusInput.ancestor.error")) }
            for (index, part) in parts.enumerated() {
                let final = index == parts.count - 1
                var next = openat(current, part, flags)
                if next < 0, final, create, errno == ENOENT {
                    guard mkdirat(current, part, 0o700) == 0 || errno == EEXIST else { throw HapticError(L10n.t("app.agentStatusInput.createDirectory.error")) }
                    next = openat(current, part, flags)
                }
                guard next >= 0 else { throw HapticError(L10n.t("app.agentStatusInput.component.error", ["part": part, "errno": errno])) }
                close(current); current = next
                guard let s = io.inspect(current), validDirectory(s, final: final) else { throw HapticError(L10n.t("app.agentStatusInput.ownership.error")) }
            }
            return current
        } catch { close(current); throw error }
    }
    init(directory: String, scheduler: ConnectionScheduler = .live, io: AgentFileIO = .live,
         notice: @escaping (String) -> Void = { print($0) }, receive: @escaping (Data) -> Void,
         unavailable: @escaping () -> Void = {}, tick: @escaping () -> Void = {}) throws {
        let opened = try Self.openDirectory(directory, create: true, io: io)
        guard let identity = io.inspect(opened) else { close(opened); throw HapticError(L10n.t("app.agentStatusInput.inspect.error")) }
        self.directory = directory; fd = opened; self.identity = identity; self.io = io
        self.scheduler = scheduler; tasks = ConnectionTasks(scheduler)
        self.notice = notice; self.receive = receive; self.unavailable = unavailable; self.tick = tick
        lastTime = scheduler.now()
        let created = openat(fd, "status.json", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        if created >= 0 { close(created) }
        else if errno != EEXIST { throw HapticError(L10n.t("app.agentStatusInput.createFile.error")) }
        switch snapshot() {
        case .stable(let bytes): previous = bytes
        case .ignore: break
        case .fault(let message): throw HapticError(message)
        }
    }
    private func same(_ a: stat, _ b: stat) -> Bool { a.st_dev == b.st_dev && a.st_ino == b.st_ino }
    private func snapshot() -> Snapshot {
        guard let anchored = io.inspect(fd), Self.validDirectory(anchored, final: true), same(anchored, identity) else {
            return .fault(L10n.t("app.agentStatusInput.identity.status"))
        }
        do {
            let current = try Self.openDirectory(directory, create: false, io: io)
            defer { close(current) }
            guard let s = io.inspect(current), same(s, identity) else { return .fault(L10n.t("app.agentStatusInput.replaced.status")) }
        } catch { return .fault(L10n.t("app.agentStatusInput.pathLost.status")) }
        let file = openat(fd, "status.json", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return .fault(L10n.t("app.agentStatusInput.fileMissing.status")) }
        defer { close(file) }
        func trusted(_ s: stat) -> Bool {
            s.st_mode & S_IFMT == S_IFREG && s.st_uid == geteuid() && s.st_mode & 0o7777 == 0o600 && s.st_nlink == 1
        }
        guard let before = io.inspect(file), trusted(before) else { return .fault(L10n.t("app.agentStatusInput.fileUntrusted.status")) }
        guard before.st_size >= 0, before.st_size <= 1024 else { return .ignore }
        guard let bytes = io.read(file, 1025) else { return .fault(L10n.t("app.agentStatusInput.readFailed.status")) }
        guard let after = io.inspect(file), trusted(after) else { return .fault(L10n.t("app.agentStatusInput.trustAfterRead.status")) }
        var linked = stat()
        guard fstatat(fd, "status.json", &linked, AT_SYMLINK_NOFOLLOW) == 0 else { return .ignore }
        guard trusted(linked) else { return .fault(L10n.t("app.agentStatusInput.trustDuringRead.status")) }
        guard bytes.count <= 1024, bytes.count == Int(before.st_size), same(before, after), same(after, linked),
              before.st_size == after.st_size,
              after.st_size == linked.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec,
              after.st_mtimespec.tv_sec == linked.st_mtimespec.tv_sec, after.st_mtimespec.tv_nsec == linked.st_mtimespec.tv_nsec,
              after.st_ctimespec.tv_sec == linked.st_ctimespec.tv_sec, after.st_ctimespec.tv_nsec == linked.st_ctimespec.tv_nsec else { return .ignore }
        do {
            let current = try Self.openDirectory(directory, create: false, io: io)
            defer { close(current) }
            guard let s = io.inspect(current), same(s, identity) else { return .fault(L10n.t("app.agentStatusInput.replacedDuringRead.status")) }
        } catch { return .fault(L10n.t("app.agentStatusInput.pathLostDuringRead.status")) }
        return .stable(bytes)
    }
    func start() {
        guard !running else { return }; running = true
        tasks.add(0.1, repeating: 0.1) { [weak self] in self?.poll() }
    }
    private func poll() {
        guard running, !polling else { return }; polling = true; defer { polling = false }
        tick(); guard running else { return }
        let now = scheduler.now()
        guard now.isFinite, now >= 0, now >= lastTime else { unavailable(); return }
        lastTime = now
        switch snapshot() {
        case .fault(let message):
            unavailable()
            if error != message || now - errorAt >= 5 { error = message; errorAt = now; notice(message) }
        case .ignore: break
        case .stable(let bytes):
            if error != nil { error = nil; notice(L10n.t("app.agentStatusInput.recovered.status")) }
            guard bytes != previous else { return }; previous = bytes
            guard AgentStatus.decode(bytes) != nil else { return }
            receive(bytes)
        }
    }
    func stop() { running = false; tasks.cancel() }
    deinit { stop(); close(fd) }
}
