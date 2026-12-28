// The Windows half of Files.swift.
//
// How each POSIX meaning is kept:
//   - "The link itself" is a handle opened with FILE_FLAG_OPEN_REPARSE_POINT and asked what it is: one step, where
//     looking first and opening after leaves a gap. Only reparse points that stand for another name count as links
//     (symbolic links and junctions); a file kept in the cloud is a reparse point too and is a file.
//   - "Mine" is the owner in the file's security descriptor against this process's token: its user, or the owner it
//     gives to what it makes.
//   - "Private" (0600, 0700) is an access list that names this user alone and is closed to what the folder above
//     would pass down. Foundation's .posixPermissions keeps only the read-only bit here.
//   - "The same file" is the volume's serial number and the file's 128-bit number.
//   - A path of 240 characters or more goes to the system whole and with the \\?\ prefix; without it the calls stop
//     at 260.
#if os(Windows)
import Foundation
import WinSDK

extension Files {
    package typealias Handle = HANDLE
    /// The system's read (ReadFile); below 0 when it fails, with the error left for GetLastError.
    package static let systemRead: Reader = { file, into, count in
        var done: DWORD = 0
        return ReadFile(file, into, DWORD(count), &done, nil) ? Int(done) : -1
    }

    // MARK: Paths and handles

    private static func wide<R>(_ path: String, _ body: (UnsafePointer<WCHAR>) throws -> R) rethrows -> R {
        var text = path
        if path.utf16.count >= 240, !path.hasPrefix(#"\\?\"#) {
            let whole = path.withCString(encodedAs: UTF16.self) { source -> String? in
                let needed = GetFullPathNameW(source, 0, nil, nil)
                guard needed > 0 else { return nil }
                var buffer = [WCHAR](repeating: 0, count: Int(needed))
                let written = GetFullPathNameW(source, needed, &buffer, nil)
                guard written > 0, written < needed else { return nil }
                return String(decoding: buffer.prefix(Int(written)), as: UTF16.self)
            }
            if let whole { text = whole.hasPrefix(#"\\"#) ? #"\\?\UNC\"# + whole.dropFirst(2) : #"\\?\"# + whole }
        }
        return try text.withCString(encodedAs: UTF16.self, body)
    }

    private static var lastError: Int32 { Int32(truncatingIfNeeded: GetLastError()) }
    private static func isMissing(_ code: Int32) -> Bool {
        code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND || code == ERROR_INVALID_NAME || code == ERROR_BAD_PATHNAME
    }

    /// An open handle on what `path` names, nil with the error left for `lastError`. Others may read, write and
    /// delete meanwhile, as they may under POSIX.
    private static func handle(_ path: String, access: DWORD, creation: Int32, flags: Int32,
                               security: UnsafeMutablePointer<SECURITY_ATTRIBUTES>? = nil) -> HANDLE? {
        let share = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let opened: HANDLE? = wide(path) { CreateFileW($0, access, share, security, DWORD(creation), DWORD(flags), nil) }
        guard let opened, opened != INVALID_HANDLE_VALUE else { return nil }
        return opened
    }

    // MARK: Whose it is

    /// The identifiers a file made by this process is owned by: the user's first, then the token's owner for new
    /// objects when it is another (the Administrators group, for a process run as administrator).
    private static let mine: [[UInt8]] = {
        var token: HANDLE? = nil
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return [] }
        defer { CloseHandle(token) }
        func identifier(_ what: TOKEN_INFORMATION_CLASS) -> [UInt8]? {
            var needed: DWORD = 0
            GetTokenInformation(token, what, nil, 0, &needed)
            guard needed > 0 else { return nil }
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(needed), alignment: 16)
            defer { buffer.deallocate() }
            guard GetTokenInformation(token, what, buffer, needed, &needed) else { return nil }
            // TOKEN_USER and TOKEN_OWNER both begin with the pointer to the identifier.
            guard let found = buffer.load(as: PSID?.self), IsValidSid(found) else { return nil }
            return Array(UnsafeRawBufferPointer(start: found, count: Int(GetLengthSid(found))))
        }
        var all: [[UInt8]] = []
        if let user = identifier(TokenUser) { all.append(user) }
        if let owner = identifier(TokenOwner), !all.contains(owner) { all.append(owner) }
        return all
    }()

    private static func same(_ identifier: PSID, _ bytes: [UInt8]) -> Bool {
        bytes.withUnsafeBytes { EqualSid(identifier, UnsafeMutableRawPointer(mutating: $0.baseAddress)) }
    }

    /// The security descriptor of an open file, for as long as `body` runs.
    private static func withSecurity<R>(of handle: HANDLE, _ what: Int32, _ body: (PSECURITY_DESCRIPTOR) -> R) -> R? {
        var needed: DWORD = 0
        GetKernelObjectSecurity(handle, SECURITY_INFORMATION(what), nil, 0, &needed)
        guard needed > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(needed), alignment: 16)
        defer { buffer.deallocate() }
        guard GetKernelObjectSecurity(handle, SECURITY_INFORMATION(what), buffer, needed, &needed) else { return nil }
        return body(buffer)
    }

    private static func owned(_ handle: HANDLE) -> Bool {
        withSecurity(of: handle, OWNER_SECURITY_INFORMATION) { descriptor in
            var owner: PSID? = nil
            var defaulted = WindowsBool(false)
            guard GetSecurityDescriptorOwner(descriptor, &owner, &defaulted), let owner else { return false }
            return mine.contains { same(owner, $0) }
        } ?? false
    }

    // MARK: What it is

    private static func facts(of handle: HANDLE) throws -> FileFacts {
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { throw Failure(.io, lastError) }
        var kind = FileFacts.Kind.file
        if info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
            var tag = FILE_ATTRIBUTE_TAG_INFO()
            // Bit 29 of a reparse tag: it stands for another name in the file system.
            if GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag, DWORD(MemoryLayout<FILE_ATTRIBUTE_TAG_INFO>.size)),
               tag.ReparseTag & 0x2000_0000 != 0 { kind = .link }
        }
        if kind != .link {
            if info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 { kind = .folder }
            else if GetFileType(handle) != DWORD(FILE_TYPE_DISK) { kind = .other }
        }
        var identity = FileIdentity(volume: UInt64(info.dwVolumeSerialNumber), high: 0,
                                    low: UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow))
        var whole = FILE_ID_INFO()
        if GetFileInformationByHandleEx(handle, FileIdInfo, &whole, DWORD(MemoryLayout<FILE_ID_INFO>.size)) {
            let halves = withUnsafeBytes(of: whole.FileId) { ($0.loadUnaligned(fromByteOffset: 8, as: UInt64.self), $0.loadUnaligned(as: UInt64.self)) }
            identity = FileIdentity(volume: whole.VolumeSerialNumber, high: halves.0, low: halves.1)
        }
        return FileFacts(kind: kind, size: Int64(info.nFileSizeHigh) << 32 | Int64(info.nFileSizeLow),
                         ownedByThisUser: owned(handle), identity: identity)
    }

    /// What `path` names, nil when nothing is there. A link at the end of the path is reported as a link unless
    /// `followLinks`; then a link that leads nowhere is nothing.
    package static func facts(_ path: String, followLinks: Bool = false) throws -> FileFacts? {
        let flags = FILE_FLAG_BACKUP_SEMANTICS | (followLinks ? 0 : FILE_FLAG_OPEN_REPARSE_POINT)
        guard let opened = handle(path, access: DWORD(READ_CONTROL), creation: OPEN_EXISTING, flags: flags) else {
            let code = lastError
            if isMissing(code) { return nil }
            throw Failure(.io, code)
        }
        defer { CloseHandle(opened) }
        return try facts(of: opened)
    }

    // MARK: Reading

    private struct Snapshot: Equatable {
        var facts: FileFacts
        var written: Int64, changed: Int64
    }
    private static func snapshot(_ handle: HANDLE) throws -> Snapshot {
        var times = FILE_BASIC_INFO()
        guard GetFileInformationByHandleEx(handle, FileBasicInfo, &times, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)) else { throw Failure(.io, lastError) }
        return Snapshot(facts: try facts(of: handle), written: times.LastWriteTime.QuadPart, changed: times.ChangeTime.QuadPart)
    }

    /// What `path` names (the link itself, when it is one) and its stamp, from one look; nil when nothing is there.
    package static func look(_ path: String) throws -> (FileFacts, FileStamp)? {
        let access = DWORD(READ_CONTROL) | DWORD(FILE_READ_ATTRIBUTES)
        guard let opened = handle(path, access: access, creation: OPEN_EXISTING, flags: FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT) else {
            let code = lastError
            if isMissing(code) { return nil }
            throw Failure(.io, code)
        }
        defer { CloseHandle(opened) }
        let seen = try snapshot(opened)
        return (seen.facts, FileStamp(identity: seen.facts.identity, size: seen.facts.size, written: [seen.written], changed: [seen.changed]))
    }
    /// Puts the file at `other` in the place of `path`, in one step, whether or not something is there.
    package static func replace(_ path: String, with other: String) -> Bool {
        wide(other) { from in wide(path) { to in MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) } }
    }
    /// Exchanges the two folders (or files), which must both be there. Windows has no single step for it: three renames,
    /// taken back when one fails, so between them `path` is missing for a moment.
    package static func swap(_ path: String, _ other: String) -> Bool {
        func move(_ from: String, _ to: String) -> Bool { wide(from) { from in wide(to) { to in MoveFileExW(from, to, DWORD(MOVEFILE_WRITE_THROUGH)) } } }
        let aside = path + ".\(UInt64.random(in: 0 ... UInt64.max)).swap"
        guard move(path, aside) else { return false }
        guard move(other, path) else { _ = move(aside, path); return false }
        guard move(aside, other) else { _ = move(path, other); _ = move(aside, path); return false }
        return true
    }
    /// Removes the file (the link itself, when it is one).
    package static func remove(_ path: String) -> Bool { wide(path) { DeleteFileW($0) } }
    /// Moves the file or folder to the Recycle Bin, without asking. Where the disk has none (a network share), it fails
    /// and the file stays: the system would delete it for good.
    package static func recycle(_ path: String) throws {
        guard try facts(path) != nil else { throw Failure(.io, Int32(ERROR_FILE_NOT_FOUND)) }
        // The shell takes a list of names, each ended by a zero and the list by another, with backslashes only.
        let names = Array(path.replacingOccurrences(of: "/", with: "\\").utf16) + [0, 0]
        let code: Int32 = names.withUnsafeBufferPointer { list in
            var bin = SHQUERYRBINFO(); bin.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
            guard SHQueryRecycleBinW(list.baseAddress, &bin) == S_OK else { return Int32(ERROR_NOT_SUPPORTED) }
            var operation = SHFILEOPSTRUCTW()
            operation.wFunc = UINT(FO_DELETE); operation.pFrom = list.baseAddress
            operation.fFlags = FILEOP_FLAGS(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT)
            let result = SHFileOperationW(&operation)
            return result == 0 && operation.fAnyOperationsAborted.boolValue ? Int32(ERROR_CANCELLED) : result
        }
        guard code == 0 else { throw Failure(.io, code) }
    }

    /// The whole of a regular file of at most `most` bytes, read through one open file. Links are followed. A folder,
    /// a pipe or a device is refused without reading, and so is a file that was replaced or written while it was read.
    package static func contents(of path: String, most: Int, reader: Reader = systemRead) throws -> Data {
        let access = DWORD(FILE_READ_DATA) | DWORD(READ_CONTROL)
        guard let opened = handle(path, access: access, creation: OPEN_EXISTING, flags: FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_SEQUENTIAL_SCAN) else {
            let code = lastError
            throw Failure(isMissing(code) ? .missing : .unopened, code)
        }
        defer { CloseHandle(opened) }
        let before = try snapshot(opened)
        guard before.facts.kind == .file else { throw Failure(.notFile) }
        guard before.facts.size <= Int64(most) else { throw Failure(.tooLarge) }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 8192)
        while data.count <= most {
            let want = most - data.count < buffer.count ? most - data.count + 1 : buffer.count
            let count = buffer.withUnsafeMutableBytes { reader(opened, $0.baseAddress!, want) }
            guard count >= 0 else { throw Failure(.io, lastError) }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.count <= most else { throw Failure(.tooLarge) }
        let after = try snapshot(opened)
        guard before == after, Int64(data.count) == after.facts.size else { throw Failure(.changed) }
        return data
    }

    // MARK: Private files and folders

    /// Security attributes for something new that only this user may open: one entry, for the user, and nothing
    /// taken from the folder above. For a folder the entry passes down to what is made inside.
    private static func withPrivateSecurity<R>(folder: Bool, _ body: (UnsafeMutablePointer<SECURITY_ATTRIBUTES>) throws -> R) throws -> R {
        guard let user = mine.first else { throw Failure(.io) }
        // An access list is its header and its entries; an entry is its header, the rights, and the identifier.
        let entry = MemoryLayout<ACCESS_ALLOWED_ACE>.size - MemoryLayout<DWORD>.size + user.count
        let size = (MemoryLayout<ACL>.size + entry + 3) & ~3
        let list = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { list.deallocate() }
        let access = list.assumingMemoryBound(to: ACL.self)
        var descriptor = SECURITY_DESCRIPTOR()
        return try withUnsafeMutablePointer(to: &descriptor) { descriptor in
            let allAccess: DWORD = 0x001F_01FF   // FILE_ALL_ACCESS
            let passedDown = folder ? DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE) : 0
            let closed = SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED)
            let built = user.withUnsafeBytes { identifier in
                InitializeAcl(access, DWORD(size), DWORD(ACL_REVISION))
                    && AddAccessAllowedAceEx(access, DWORD(ACL_REVISION), passedDown, allAccess, UnsafeMutableRawPointer(mutating: identifier.baseAddress))
                    && InitializeSecurityDescriptor(descriptor, DWORD(SECURITY_DESCRIPTOR_REVISION))
                    && SetSecurityDescriptorDacl(descriptor, true, access, false)
                    && SetSecurityDescriptorControl(descriptor, closed, closed)
            }
            guard built else { throw Failure(.io, lastError) }
            var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: descriptor, bInheritHandle: false)
            return try body(&attributes)
        }
    }

    private static func writeAll(_ handle: HANDLE, _ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                var count: DWORD = 0
                let want = DWORD(min(bytes.count - done, 1 << 20))
                guard WriteFile(handle, bytes.baseAddress! + done, want, &count, nil), count > 0 else { return false }
                done += Int(count)
            }
            return true
        }
    }

    /// The file `names` lead to from the folder `root`, no link followed.
    package static func contents(in root: String, at names: [String], most: Int) throws -> Data {
        try contentsByPath(in: root, at: names, most: most)
    }

    /// Writes all of `data` to the C runtime's descriptor `fd` (standard output, a pipe); false once a write fails.
    package static func writeAll(descriptor fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let written = Int(_write(fd, raw.baseAddress! + offset, UInt32(min(raw.count - offset, Int(Int32.max)))))
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }

    /// Adds `data` to the end of the file at `path`, making it (for this user only) when it is not there. A link at
    /// `path` is refused, not written through.
    package static func appendPrivate(_ data: Data, to path: String) throws {
        try withPrivateSecurity(folder: false) { security in
            let access = DWORD(FILE_APPEND_DATA) | DWORD(READ_CONTROL)
            guard let opened = handle(path, access: access, creation: OPEN_ALWAYS, flags: FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
                                      security: security) else { throw Failure(.io, lastError) }
            defer { CloseHandle(opened) }
            let kind = try facts(of: opened).kind
            guard kind == .file else { throw Failure(kind == .link ? .link : .notFile) }
            guard writeAll(opened, data) else { throw Failure(.io, lastError) }
        }
    }

    /// The file at `path` open for adding to its end, made for this user only when it is not there; a link is refused.
    /// Written on a Mac and never compiled, like `look` above (FilesTests has its test).
    package static func openAppending(_ path: String) throws -> FileHandle {
        FileHandle(fileDescriptor: try appendingDescriptor(path), closeOnDealloc: true)
    }
    /// The C runtime's descriptor that `openAppending` wraps; the caller closes it.
    private static func appendingDescriptor(_ path: String) throws -> Int32 {
        try withPrivateSecurity(folder: false) { security in
            let access = DWORD(FILE_APPEND_DATA) | DWORD(READ_CONTROL)
            guard let opened = handle(path, access: access, creation: OPEN_ALWAYS, flags: FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
                                      security: security) else { throw Failure(.io, lastError) }
            let kind: FileFacts.Kind
            do { kind = try facts(of: opened).kind } catch { CloseHandle(opened); throw error }
            guard kind == .file else { CloseHandle(opened); throw Failure(kind == .link ? .link : .notFile) }
            // The descriptor owns the handle from here on.
            let fd = _open_osfhandle(Int(bitPattern: opened), _O_APPEND)
            guard fd >= 0 else { CloseHandle(opened); throw Failure(.io) }
            return fd
        }
    }

    /// Puts `data` at `path` as a file only this user can open, in one step: whoever reads `path` sees the old file
    /// whole or the new one whole. What was at `path` is replaced (a link itself, not what it points at).
    package static func writePrivate(_ data: Data, to path: String) throws {
        let temporary = path + ".\(UInt64.random(in: 0 ... UInt64.max)).tmp"
        try withPrivateSecurity(folder: false) { security in
            let access = DWORD(FILE_WRITE_DATA) | DWORD(FILE_APPEND_DATA)
            guard let opened = handle(temporary, access: access, creation: CREATE_NEW, flags: FILE_ATTRIBUTE_NORMAL, security: security) else {
                throw Failure(.io, lastError)
            }
            var code: Int32 = 0
            if !writeAll(opened, data) || !FlushFileBuffers(opened) { code = lastError == 0 ? ERROR_WRITE_FAULT : lastError }
            CloseHandle(opened)
            if code == 0 {
                let moved = wide(temporary) { from in wide(path) { to in MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) } }
                if !moved { code = lastError }
            }
            guard code == 0 else {
                _ = wide(temporary) { DeleteFileW($0) }
                throw Failure(.io, code)
            }
        }
    }

    /// The same for a script: here what can be run follows from its name.
    package static func writeProgram(_ data: Data, to path: String) throws { try writePrivate(data, to: path) }

    /// The folder a path is in, nil at a root.
    private static func parent(_ path: String) -> String? {
        var trimmed = Substring(path)
        while let last = trimmed.last, last == "\\" || last == "/" { trimmed = trimmed.dropLast() }
        guard let cut = trimmed.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return nil }
        let above = trimmed[..<cut]
        return above.isEmpty || above.hasSuffix(":") || above.hasSuffix("\\") || above.hasSuffix("/") ? nil : String(above)
    }

    /// Makes the folder at `path`, and the folders above it that are missing, for this user only. A folder that is
    /// already there is left as it is.
    package static func makePrivateFolder(_ path: String) throws {
        var missing: [String] = []
        var at: String? = path
        while let here = at {
            if let found = try facts(here, followLinks: true) {
                guard found.kind == .folder else { throw Failure(.notFile) }
                break
            }
            missing.append(here)
            at = parent(here)
        }
        try withPrivateSecurity(folder: true) { security in
            for folder in missing.reversed() {
                guard wide(folder, { CreateDirectoryW($0, security) }) || lastError == ERROR_ALREADY_EXISTS else { throw Failure(.io, lastError) }
            }
        }
    }

    /// Whether what `path` names (the link itself, when it is one) is this user's and nobody else may open it: its
    /// access list takes nothing from the folder above, and every entry in it lets this user in.
    package static func isPrivate(_ path: String) -> Bool {
        guard let user = mine.first,
              let opened = handle(path, access: DWORD(READ_CONTROL), creation: OPEN_EXISTING, flags: FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
        else { return false }
        defer { CloseHandle(opened) }
        guard owned(opened) else { return false }
        return withSecurity(of: opened, DACL_SECURITY_INFORMATION) { descriptor in
            var control: SECURITY_DESCRIPTOR_CONTROL = 0
            var revision: DWORD = 0
            guard GetSecurityDescriptorControl(descriptor, &control, &revision), control & SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED) != 0 else { return false }
            var present = WindowsBool(false), defaulted = WindowsBool(false)
            var list: PACL? = nil
            // No list at all lets everyone in.
            guard GetSecurityDescriptorDacl(descriptor, &present, &list, &defaulted), present.boolValue, let list, list.pointee.AceCount > 0 else { return false }
            for index in 0..<DWORD(list.pointee.AceCount) {
                var entry: LPVOID? = nil
                guard GetAce(list, index, &entry), let entry else { return false }
                guard entry.load(as: ACE_HEADER.self).AceType == BYTE(ACCESS_ALLOWED_ACE_TYPE) else { return false }
                // An allowing entry: its header, the rights, then the identifier.
                guard same(entry + MemoryLayout<ACE_HEADER>.size + MemoryLayout<DWORD>.size, user) else { return false }
            }
            return true
        } ?? false
    }

    // MARK: Descriptors (XP-312: the usage log's writer)
    //
    // Written on a Mac, compiled and run on Windows (DSRuntimeTests' usage log tests): the C runtime's descriptors over handles opened here, as the POSIX half
    // gives them. A folder cannot be flushed on Windows (FlushFileBuffers needs write access to it); `systemSync` on
    // the descriptor of a folder answers 0, since NTFS keeps its own metadata journal.

    /// A lock file only one process holds at a time (opened with no sharing), open for as long as it is held; -1 when
    /// another holds it or it cannot be made.
    package static func lockExclusive(_ path: String) -> Int32 {
        let opened: HANDLE? = wide(path) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let opened, opened != INVALID_HANDLE_VALUE else { return -1 }
        let fd = _open_osfhandle(Int(bitPattern: opened), _O_RDWR)
        if fd < 0 { CloseHandle(opened) }
        return fd
    }
    /// The file at `path` open for adding to its end, made for this user only when it is not there; -1 when it cannot be.
    package static func openAppendDescriptor(_ path: String) -> Int32 { (try? appendingDescriptor(path)) ?? -1 }
    /// What `path` names open for reading (a file or a folder), to be synced and closed; -1 when it cannot be.
    package static func openReadDescriptor(_ path: String) -> Int32 {
        // Flushing a file needs write access on Windows (FlushFileBuffers): asked for first, read only if refused.
        guard let opened = handle(path, access: DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), creation: OPEN_EXISTING, flags: FILE_FLAG_BACKUP_SEMANTICS)
            ?? handle(path, access: DWORD(GENERIC_READ), creation: OPEN_EXISTING, flags: FILE_FLAG_BACKUP_SEMANTICS) else { return -1 }
        let fd = _open_osfhandle(Int(bitPattern: opened), _O_RDONLY)
        if fd < 0 { CloseHandle(opened) }
        return fd
    }
    /// Where the end of the open file is; -1 when it cannot be told.
    package static func endOffset(_ fd: Int32) -> Int64 { _lseeki64(fd, 0, SEEK_END) }
    package static func closeDescriptor(_ fd: Int32) { _ = _close(fd) }
    /// The C runtime's write; below 0 when it fails, with the reason left for `lastErrorCode`.
    package static func systemWrite(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        Int(_write(fd, bytes, UInt32(min(count, Int(Int32.max)))))
    }
    /// What has been written to the open file reaches the disk; 0 when it did (and for a folder, see above).
    package static func systemSync(_ fd: Int32) -> Int32 {
        let file = HANDLE(bitPattern: _get_osfhandle(fd))
        var info = BY_HANDLE_FILE_INFORMATION()
        if let file, GetFileInformationByHandle(file, &info), info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 { return 0 }
        return _commit(fd)
    }
    /// The reason the last call failed (the C runtime's errno).
    package static var lastErrorCode: Int32 { var code: Int32 = 0; _get_errno(&code); return code }
    /// The last call was cut short by a signal and may be made again: never on Windows.
    package static var interrupted: Bool { false }
}

/// The file system the configuration is kept in. macOS has the POSIX one, whose calls its fault tests replace.
package struct ConfigurationFileSystem {
    package init() {}
    /// For tests, as on macOS; here no folder is checked by the ones above it.
    package init(trusting root: String) {}
    package func folder(_ path: String, create: Bool) throws -> any PrivateFolder { try PathFolder(path, create: create) }
}
#endif
