// The macOS half of Files.swift: the POSIX calls DSConfig made, in one place.
//
// It follows the calls that stood in Configuration+JSON.swift, Assets.swift, ConfigHistory.swift and ToolInbox.swift.
#if !os(Windows)
import Foundation

extension Files {
    package typealias Handle = Int32
    /// The system's read.
    package static let systemRead: Reader = { read($0, $1, $2) }

    private static func facts(from info: stat) -> FileFacts {
        let type = info.st_mode & S_IFMT
        let kind: FileFacts.Kind = type == S_IFREG ? .file : type == S_IFDIR ? .folder : type == S_IFLNK ? .link : .other
        return FileFacts(kind: kind, size: Int64(info.st_size), ownedByThisUser: info.st_uid == getuid(),
                         identity: FileIdentity(volume: UInt64(truncatingIfNeeded: info.st_dev), high: 0,
                                                low: UInt64(truncatingIfNeeded: info.st_ino)))
    }

    /// What `path` names, nil when nothing is there. A link at the end of the path is reported as a link unless
    /// `followLinks`; then a link that leads nowhere is nothing.
    package static func facts(_ path: String, followLinks: Bool = false) throws -> FileFacts? {
        var info = stat()
        let result = followLinks ? stat(path, &info) : lstat(path, &info)
        guard result == 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw Failure(.io, code)
        }
        return facts(from: info)
    }

    /// What `path` names (the link itself, when it is one) and its stamp, from one look; nil when nothing is there.
    package static func look(_ path: String) throws -> (FileFacts, FileStamp)? {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw Failure(.io, code)
        }
        let facts = facts(from: info)
        return (facts, FileStamp(identity: facts.identity, size: facts.size,
                                 written: [Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec)],
                                 changed: [Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)]))
    }
    /// Puts the file at `other` in the place of `path`, in one step, whether or not something is there.
    package static func replace(_ path: String, with other: String) -> Bool { rename(other, path) == 0 }
    /// Exchanges the two folders (or files), which must both be there. In one step: nobody sees either missing.
    package static func swap(_ path: String, _ other: String) -> Bool { renamex_np(path, other, UInt32(RENAME_SWAP)) == 0 }
    /// Removes the file (the link itself, when it is one).
    package static func remove(_ path: String) -> Bool { unlink(path) == 0 }
    /// Moves the file or folder to the user's Trash.
    package static func recycle(_ path: String) throws { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }

    /// The whole of a regular file of at most `most` bytes, read through one open file. Links are followed. A folder,
    /// a pipe or a device is refused without reading (a pipe is opened without waiting for its other end), and so is
    /// a file that was replaced or written while it was read.
    package static func contents(of path: String, most: Int, reader: Reader = systemRead) throws -> Data {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let code = errno
            throw Failure(code == ENOENT ? .missing : .unopened, code)
        }
        defer { _ = close(fd) }
        return try whole(fd, most, reader)
    }
    /// The same for the file `names` lead to from the folder `root`: single names, looked up one in another, with no
    /// link followed at any of them (nor at `root`).
    package static func contents(in root: String, at names: [String], most: Int) throws -> Data {
        var fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure(.missing, errno) }
        defer { _ = close(fd) }
        for (index, name) in names.enumerated() {
            let next = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC | (index == names.count - 1 ? 0 : O_DIRECTORY))
            guard next >= 0 else {
                let code = errno
                throw Failure(code == ENOENT ? .missing : .unopened, code)
            }
            _ = close(fd); fd = next
        }
        return try whole(fd, most, systemRead)
    }
    private static func whole(_ fd: Int32, _ most: Int, _ reader: Reader) throws -> Data {
        var before = stat()
        guard fstat(fd, &before) == 0 else { throw Failure(.io, errno) }
        guard before.st_mode & S_IFMT == S_IFREG else { throw Failure(.notFile) }
        guard before.st_size <= Int64(most) else { throw Failure(.tooLarge) }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 8192)
        while data.count <= most {
            let want = most - data.count < buffer.count ? most - data.count + 1 : buffer.count
            let count = buffer.withUnsafeMutableBytes { reader(fd, $0.baseAddress!, want) }
            guard count >= 0 else { throw Failure(.io, errno) }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.count <= most else { throw Failure(.tooLarge) }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_size == after.st_size, Int64(data.count) == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw Failure(.changed)
        }
        return data
    }

    /// Adds `data` to the end of the file at `path`, making it (for this user only) when it is not there. A link at
    /// `path` is refused, not written through.
    package static func appendPrivate(_ data: Data, to path: String) throws {
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            let code = errno
            throw Failure(code == ELOOP ? .link : .io, code)
        }
        defer { _ = close(fd) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard written == data.count else { throw Failure(.io, errno) }
    }

    /// The file at `path` open for adding to its end, made for this user only when it is not there; a link is refused.
    package static func openAppending(_ path: String) throws -> FileHandle {
        let fd = open(path, O_CREAT | O_WRONLY | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { let code = errno; throw Failure(code == ELOOP ? .link : .io, code) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Puts `data` at `path` as a file only this user can open, in one step: whoever reads `path` sees the old file
    /// whole or the new one whole. What was at `path` is replaced (a link itself, not what it points at).
    package static func writePrivate(_ data: Data, to path: String) throws { try put(data, at: path, mode: 0o600) }
    /// The same for a script that only this user can run.
    package static func writeProgram(_ data: Data, to path: String) throws { try put(data, at: path, mode: 0o700) }
    private static func put(_ data: Data, at path: String, mode: mode_t) throws {
        let temporary = path + ".\(UInt64.random(in: 0 ... UInt64.max)).tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else { throw Failure(.io, errno) }
        var code: Int32 = 0
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if written != data.count { code = written < 0 ? errno : EIO }
        if code == 0, fsync(fd) != 0 { code = errno }
        _ = close(fd)
        if code == 0, rename(temporary, path) != 0 { code = errno }
        guard code == 0 else {
            _ = unlink(temporary)
            throw Failure(.io, code)
        }
    }

    /// Makes the folder at `path`, and the folders above it that are missing, for this user only. A folder that is
    /// already there is left as it is.
    package static func makePrivateFolder(_ path: String) throws {
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            let kind = try? facts(path, followLinks: true)?.kind
            throw Failure(kind != nil && kind != .folder ? .notFile : .io, Int32((error as NSError).code))
        }
    }

    /// Writes all of `data` to the open descriptor `fd` (a pipe, a socket, a file), retrying when a signal cut a
    /// write short; false once a write fails.
    package static func writeAll(descriptor fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if written < 0, errno == EINTR { continue }
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }

    /// Whether what `path` names (the link itself, when it is one) is this user's and nobody else may open it.
    package static func isPrivate(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return info.st_uid == getuid() && info.st_mode & 0o077 == 0
    }

    // MARK: Descriptors (XP-312: the usage log's writer)

    /// A lock file only one process holds at a time, open for as long as it is held; -1 when another holds it or it
    /// cannot be made.
    package static func lockExclusive(_ path: String) -> Int32 {
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return -1 }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { _ = close(fd); return -1 }
        return fd
    }
    /// The file at `path` open for adding to its end, made for this user only when it is not there; -1 when it cannot be.
    package static func openAppendDescriptor(_ path: String) -> Int32 { open(path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, 0o600) }
    /// What `path` names open for reading (a file or a folder), to be synced and closed; -1 when it cannot be.
    package static func openReadDescriptor(_ path: String) -> Int32 { open(path, O_RDONLY | O_CLOEXEC) }
    /// Where the end of the open file is; -1 when it cannot be told.
    package static func endOffset(_ fd: Int32) -> Int64 { Int64(lseek(fd, 0, SEEK_END)) }
    package static func closeDescriptor(_ fd: Int32) { _ = close(fd) }
    /// The system's write; below 0 when it fails, with the reason left for `lastErrorCode`.
    package static func systemWrite(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { write(fd, bytes, count) }
    /// What has been written to the open file (or folder) reaches the disk; 0 when it did.
    package static func systemSync(_ fd: Int32) -> Int32 { fsync(fd) }
    /// The reason the last call failed (errno).
    package static var lastErrorCode: Int32 { errno }
    /// The last call was cut short by a signal and may be made again.
    package static var interrupted: Bool { errno == EINTR }
}
#endif
