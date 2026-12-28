// PlatformHost on Windows, running tools and archives (XP-116), each without a console window (`WindowsChild`).
//
// "As in the user's terminal" is this process's own environment, with the folders added to the system's and the user's
// search path since this process started: they are read from the registry at every call, so a tool installed while the
// app runs is found at once. Only the search path is read again; every other variable is as it was at the start.
import Foundation
import PAL
import PlatformWindows
import WinSDK

extension PlatformHost {
    public static let processRunner: any ProcessRunner = HostProcessRunner()
    public static let archive: any Archive = HostArchive()
}

/// The environment with one more set of variables. Windows' names ignore case ("Path" and "PATH" are one variable),
/// so a new value replaces whatever spelling was there.
func mergedEnvironment(_ base: [String: String], _ added: [String: String]) -> [String: String] {
    var merged = base
    for (name, value) in added {
        for existing in merged.keys where existing.caseInsensitiveCompare(name) == .orderedSame { merged[existing] = nil }
        merged[name] = value
    }
    return merged
}

private func variable(_ name: String) -> String? {
    ProcessInfo.processInfo.environment.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
}

/// The search path a terminal opened now would have, for a process that started earlier.
package enum TerminalPath {
    /// `own` as it is, then the folders of `stored` (search paths as the registry has them, `%NAME%` and all) that it
    /// lacks, in their order. Case and a closing backslash make no other folder.
    package static func merged(_ own: String, stored: [String], variable: (String) -> String?) -> String {
        func key(_ folder: String) -> String {
            var folder = folder.lowercased()
            while folder.hasSuffix("\\") { folder.removeLast() }
            return folder
        }
        var seen = Set(CommandLookup.folders(own, separator: ";").map(key))
        let new = stored.flatMap { CommandLookup.folders(expanded($0, variable), separator: ";") }.filter { seen.insert(key($0)).inserted }
        guard !new.isEmpty else { return own }
        return own + (own.isEmpty || own.hasSuffix(";") ? "" : ";") + new.joined(separator: ";")
    }

    /// `%NAME%` replaced by its value; a name nobody set stays as written, as Windows leaves it.
    private static func expanded(_ text: String, _ variable: (String) -> String?) -> String {
        var parts = text.components(separatedBy: "%")[...], result = parts.removeFirst()
        while let name = parts.popFirst() {
            // The last part has no closing percent sign.
            if !parts.isEmpty, let value = variable(name) { result += value + parts.removeFirst() } else { result += "%" + name }
        }
        return result
    }

    /// Read at every call. Nil only when this process has no search path and the registry gives none.
    static func now() -> String? {
        let own = variable("PATH")
        let stored = [(HKEY_LOCAL_MACHINE, #"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"#), (HKEY_CURRENT_USER, "Environment")]
            .compactMap { read($0.0, $0.1) }
        let path = merged(own ?? "", stored: stored, variable: variable)
        return path.isEmpty ? own : path
    }

    private static func read(_ root: HKEY?, _ key: String) -> String? {
        let key = Array(key.utf16) + [0], name = Array("Path".utf16) + [0]
        let kind = DWORD(RRF_RT_REG_SZ) | DWORD(RRF_RT_REG_EXPAND_SZ) | DWORD(RRF_NOEXPAND)
        var size: DWORD = 0
        guard RegGetValueW(root, key, name, kind, nil, nil, &size) == ERROR_SUCCESS, size > 1 else { return nil }
        var units = [UInt16](repeating: 0, count: Int(size) / 2 + 1)
        size = DWORD(units.count * 2)
        guard RegGetValueW(root, key, name, kind, nil, &units, &size) == ERROR_SUCCESS else { return nil }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}

final class HostProcessRunner: ProcessRunner, @unchecked Sendable {
    private final class Run: @unchecked Sendable {
        private let lock = NSLock()
        private var process: WindowsChild?, cancelled = false, late = false
        var isCancelled: Bool { lock.withLock { cancelled } }
        var timedOut: Bool { lock.withLock { late } }
        /// False when the run was cancelled before the tool started: it is stopped at once.
        func started(_ process: WindowsChild) -> Bool {
            lock.withLock { self.process = process; return !cancelled }
        }
        func cancel() { stop { cancelled = true } }
        func timeOut() { stop { late = true } }
        private func stop(_ mark: () -> Void) {
            let running: WindowsChild? = lock.withLock { mark(); return process }
            if let running, running.isRunning { running.end() }
        }
    }

    /// What one reader thread read; looked at only after that thread signalled.
    private final class Collected: @unchecked Sendable { var data = Data() }

    func locate(_ command: String, searchFirst: [String], asInTerminal: Bool) -> String? {
        find(command, searchFirst: searchFirst, path: asInTerminal ? TerminalPath.now() : variable("PATH"))
    }
    private func find(_ command: String, searchFirst: [String], path: String?) -> String? {
        let folders = searchFirst + CommandLookup.folders(path ?? "", separator: ";")
        let extensions = CommandLookup.folders(variable("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD", separator: ";")
        return CommandLookup.find(command, in: folders, extensions: extensions, separator: "\\") {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && !isFolder.boolValue
        }
    }

    func run(_ request: ProcessRequest, done: @escaping (ProcessResult) -> Void) -> Cancellation {
        let run = Run()
        let report: (ProcessResult) -> Void = { result in
            PlatformHost.engineLoop.post { if !run.isCancelled { done(result) } }
        }
        let thread = Thread { [self] in
            let terminal = request.asInTerminal ? TerminalPath.now() : nil
            guard let path = find(request.command, searchFirst: request.searchFirst, path: terminal ?? variable("PATH")) else {
                report(ProcessResult(ending: .notStarted("not found: \(request.command)"))); return
            }
            let own = ProcessInfo.processInfo.environment
            let environment = mergedEnvironment(terminal.map { mergedEnvironment(own, ["PATH": $0]) } ?? own, request.environment)
            let process: WindowsChild, output: WindowsPipe, errors: WindowsPipe, feed: WindowsPipe?
            do {
                output = try WindowsPipe(.fromChild); errors = try WindowsPipe(.fromChild); feed = try request.input.map { _ in try WindowsPipe(.toChild) }
                process = try WindowsChild.start(path, request.arguments, environment: environment, directory: request.workingDirectory,
                                                 input: feed, output: output, errors: errors)
            } catch {
                report(ProcessResult(ending: .notStarted(String(describing: error)))); return
            }
            if !run.started(process) { process.end() }
            // Both pipes are read to their end while the tool runs: a tool that fills one would otherwise wait forever.
            let outputData = Collected(), errorData = Collected()
            let read = DispatchSemaphore(value: 0)
            Thread { outputData.data = output.readToEnd(); read.signal() }.start()
            Thread { errorData.data = errors.readToEnd(); read.signal() }.start()
            if let input = request.input, let feed { Thread { feed.write(input) }.start() }
            if let timeout = request.timeout {
                // A thread that sleeps in short steps, not a dispatch timer (roadmap.md §9 R22).
                Thread {
                    let deadline = Date(timeIntervalSinceNow: timeout)
                    while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
                    if process.isRunning { run.timeOut() }
                }.start()
            }
            let code = process.wait()
            read.wait(); read.wait()
            // Windows has no signals: a tool ended from outside has an exit code like any other.
            let ending: ProcessResult.Ending = run.timedOut ? .timedOut : .exited(code)
            report(ProcessResult(ending: ending, output: outputData.data, errorOutput: errorData.data))
        }
        thread.name = "ds-control.tool"
        thread.start()
        return Cancellation { run.cancel() }
    }
}

struct HostArchiveError: Error, CustomStringConvertible {
    let description: String
}

/// Zip files through the system's own `tar.exe` (bsdtar, which reads and writes zip; in every Windows since 1803).
final class HostArchive: Archive {
    /// Generous bounds for anything the app packs; the setup package has its own, tighter ones.
    static let maxEntries = 65535, maxTotalBytes = 1024 * 1024 * 1024
    private var tool: String { (variable("SystemRoot") ?? #"C:\Windows"#) + #"\System32\tar.exe"# }

    private func tar(_ arguments: [String]) throws -> Data {
        let process: WindowsChild, output: WindowsPipe
        do {
            output = try WindowsPipe(.fromChild)
            process = try WindowsChild.start(tool, arguments, input: nil, output: output, errors: nil)
        } catch { throw HostArchiveError(description: "tar.exe did not start: \(error)") }
        let data = output.readToEnd(), code = process.wait()
        guard code == 0 else { throw HostArchiveError(description: "tar.exe ended with \(code)") }
        return data
    }

    func pack(folder: String, into archive: String) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw HostArchiveError(description: "no such folder: \(folder)")
        }
        // The folder's own items by name, not ".": entries are then "a/b", never "./a/b", which the check on
        // unpacking refuses (as the setup package always has). A name the tool would read as a switch or as another
        // archive to include is refused here.
        let items = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        if let odd = items.first(where: { $0.hasPrefix("-") || $0.hasPrefix("@") }) {
            throw HostArchiveError(description: "a name the archive tool cannot take: " + odd)
        }
        guard !items.isEmpty else { throw HostArchiveError(description: "nothing to pack in " + folder) }
        // -a: the format follows the file's ending, so `.zip` is a zip file.
        _ = try tar(["-a", "-c", "-f", archive, "-C", folder] + items)
    }

    func unpack(_ archive: String, into folder: String) throws {
        // The same check as on macOS, on the file itself and before the tool sees it: no entry that leaves the folder,
        // no link, nothing absurdly large.
        guard let data = FileManager.default.contents(atPath: archive) else { throw HostArchiveError(description: "no such archive: \(archive)") }
        do { try ZipDirectory.check(data, maxEntries: Self.maxEntries, maxTotalBytes: Self.maxTotalBytes) } catch {
            throw HostArchiveError(description: "the archive is refused: \(error)")
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        _ = try tar(["-x", "-f", archive, "-C", folder])
    }
}
