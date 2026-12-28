// A program started without a console window. DS Control has no console of its own, so Windows gives each console tool it
// starts through Foundation's `Process` a new one: an empty Terminal window in front of what the user is doing. Whatever this
// program runs on Windows starts here (`OneAppTests` looks for a `Process()` elsewhere).
import Foundation
import WinSDK

public final class WindowsChild: @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        init(_ what: String) { description = what + " \(GetLastError())" }
    }
    let process: HANDLE
    private init(_ process: HANDLE) { self.process = process }
    deinit { CloseHandle(process) }

    public var isRunning: Bool { WaitForSingleObject(process, 0) == DWORD(WAIT_TIMEOUT) }
    public func end() { TerminateProcess(process, 1) }
    /// Its exit code, once it is over.
    public func wait() -> Int32 {
        WaitForSingleObject(process, INFINITE)
        var code: DWORD = 1
        GetExitCodeProcess(process, &code)
        return Int32(bitPattern: code)
    }

    /// `input`, `output`, `errors`: handles it may inherit, nil: none. It gets these and no other of this program's, so a tool that
    /// runs beside it never keeps its pipes open. `environment`: nil is this program's own. `prepare` runs before its first instruction.
    static func start(_ program: String, _ arguments: [String], environment: [String: String]? = nil, directory: String? = nil,
                      input: HANDLE? = nil, output: HANDLE? = nil, errors: HANDLE? = nil, prepare: ((HANDLE) throws -> Void)? = nil) throws -> WindowsChild {
        var given: [HANDLE?] = []
        for case let handle? in [input, output, errors] where !given.contains(handle) { given.append(handle) }
        let handles = UnsafeMutablePointer<HANDLE?>.allocate(capacity: max(1, given.count))
        defer { handles.deallocate() }
        for (index, handle) in given.enumerated() { handles[index] = handle }

        var size: SIZE_T = 0
        InitializeProcThreadAttributeList(nil, 1, 0, &size)
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { memory.deallocate() }
        let list = LPPROC_THREAD_ATTRIBUTE_LIST(memory)
        guard InitializeProcThreadAttributeList(list, 1, 0, &size) else { throw Failure("InitializeProcThreadAttributeList") }
        defer { DeleteProcThreadAttributeList(list) }
        if !given.isEmpty {
            guard UpdateProcThreadAttribute(list, 0, 0x0002_0002, handles, SIZE_T(given.count * MemoryLayout<HANDLE?>.stride), nil, nil) else {   // PROC_THREAD_ATTRIBUTE_HANDLE_LIST
                throw Failure("UpdateProcThreadAttribute")
            }
        }
        var startup = STARTUPINFOEXW()
        startup.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        if !given.isEmpty {
            startup.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
            startup.StartupInfo.hStdInput = input; startup.StartupInfo.hStdOutput = output; startup.StartupInfo.hStdError = errors
        }
        startup.lpAttributeList = list

        // A script is run by cmd.exe, which takes the outermost quotes off the line: without a pair of its own the script's path loses them.
        let words = ([program] + arguments).map(quoted).joined(separator: " "), script = [".cmd", ".bat"].contains { program.lowercased().hasSuffix($0) }
        var line = wide(script ? "\"" + words + "\"" : words)
        var block = environment.map { all in
            Array(all.sorted { $0.key.uppercased() < $1.key.uppercased() }.map { $0.key + "=" + $0.value + "\0" }.joined().utf16) + [0, 0]
        }
        var folder = directory.map { wide(windows($0)) }
        var made = PROCESS_INFORMATION()
        let flags = DWORD(CREATE_SUSPENDED) | DWORD(CREATE_NO_WINDOW) | DWORD(CREATE_UNICODE_ENVIRONMENT) | DWORD(EXTENDED_STARTUPINFO_PRESENT)
        func pointer<T, R>(_ values: inout [T]?, _ body: (UnsafeMutablePointer<T>?) -> R) -> R {
            guard var some = values else { return body(nil) }
            return some.withUnsafeMutableBufferPointer { body($0.baseAddress) }
        }
        let started = withUnsafeMutablePointer(to: &startup) { startup in
            startup.withMemoryRebound(to: STARTUPINFOW.self, capacity: 1) { startup in
                pointer(&block) { block in
                    pointer(&folder) { folder in
                        CreateProcessW(wide(windows(program)), &line, nil, nil, !given.isEmpty, flags, block, folder, startup, &made)
                    }
                }
            }
        }
        guard started, let process = made.hProcess, let thread = made.hThread else { throw Failure("CreateProcess") }
        defer { CloseHandle(thread) }
        let child = WindowsChild(process)
        do {
            try prepare?(process)
            guard ResumeThread(thread) != DWORD.max else { throw Failure("ResumeThread") }
        } catch { child.end(); throw error }
        return child
    }

    /// With its input and output in pipes (`output` and `errors` nil: what it says there goes nowhere).
    public static func start(_ program: String, _ arguments: [String], environment: [String: String]? = nil, directory: String? = nil,
                             input: WindowsPipe?, output: WindowsPipe?, errors: WindowsPipe?) throws -> WindowsChild {
        guard let nothing = file("NUL", DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(OPEN_EXISTING)) else { throw Failure("CreateFile") }
        // Its ends are closed here once it has them, or could not be started: the reader then sees the end.
        defer { CloseHandle(nothing); for pipe in [input, output, errors] { pipe?.closeTheirs() } }
        return try start(program, arguments, environment: environment, directory: directory,
                         input: input?.theirs ?? nothing, output: output?.theirs ?? nothing, errors: errors?.theirs ?? nothing)
    }

    /// A file a child may inherit.
    static func file(_ path: String, _ access: DWORD, _ how: DWORD) -> HANDLE? {
        var inherited = WindowsPipe.inherited
        let file = CreateFileW(wide(path), access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &inherited, how, DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        return file == INVALID_HANDLE_VALUE ? nil : file
    }
    static func windows(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "\\") }
    /// One word of a command line, as `CommandLineToArgvW` takes it apart again.
    static func quoted(_ word: String) -> String {
        guard word.isEmpty || word.contains(where: { " \t\n\u{B}\"".contains($0) }) else { return word }
        var out = "\"", slashes = 0
        for character in word.unicodeScalars {
            if character == "\\" { slashes += 1; continue }
            out += String(repeating: "\\", count: character == "\"" ? slashes * 2 + 1 : slashes)
            slashes = 0
            out.unicodeScalars.append(character)
        }
        return out + String(repeating: "\\", count: slashes * 2) + "\""
    }
}

/// A pipe between this program and a child of it. Only the child's end can be inherited.
public final class WindowsPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var mine: HANDLE?, other: HANDLE?
    static var inherited: SECURITY_ATTRIBUTES { SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil, bInheritHandle: true) }

    public enum Way { case toChild, fromChild }
    public init(_ way: Way) throws {
        var read: HANDLE?, write: HANDLE?, inherited = Self.inherited
        guard CreatePipe(&read, &write, &inherited, 0) else { throw WindowsChild.Failure("CreatePipe") }
        (mine, other) = way == .toChild ? (write, read) : (read, write)
        SetHandleInformation(mine, DWORD(HANDLE_FLAG_INHERIT), 0)
    }
    deinit { close(); closeTheirs() }

    var theirs: HANDLE? { lock.withLock { other } }
    func closeTheirs() { if let handle = lock.withLock({ let was = other; other = nil; return was }) { CloseHandle(handle) } }
    /// This program's end. Not while another thread reads or writes it.
    public func close() { if let handle = lock.withLock({ let was = mine; mine = nil; return was }) { CloseHandle(handle) } }

    /// All of it, once the last one who writes to it is gone.
    public func readToEnd() -> Data {
        guard let handle = lock.withLock({ mine }) else { return Data() }
        var all = Data(), part = [UInt8](repeating: 0, count: 65536), count: DWORD = 0
        while ReadFile(handle, &part, DWORD(part.count), &count, nil) { all.append(contentsOf: part.prefix(Int(count))) }
        return all
    }
    /// Then closes it. A child that is gone takes nothing more.
    public func write(_ data: Data) {
        guard let handle = lock.withLock({ mine }) else { return }
        var rest = [UInt8](data)[...]
        while !rest.isEmpty {
            var count: DWORD = 0
            let took = rest.withUnsafeBytes { WriteFile(handle, $0.baseAddress, DWORD(min($0.count, 1 << 20)), &count, nil) }
            guard took else { break }
            rest = rest.dropFirst(Int(count))
        }
        close()
    }
}
