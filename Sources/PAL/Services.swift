// Processes, files and the system's services: running a tool, asking the
// shell to open things, archives, small secrets, start at login, what the app needs granted, the system's settings
// the app follows, restarting itself, speech to text and text to speech.
//
// Each interface says what the runtime wants, in its own words; how a system does it is its implementation's
// (macOS: PlatformMac; Windows: PlatformWindows, P2). PALTesting has a fake of each.

import Foundation

// MARK: running a tool

public struct ProcessRequest: Equatable, Sendable {
    /// A command name to look up, or a path.
    public var command: String
    public var arguments: [String]
    /// Variables added to (or replacing those of) the environment the tool gets.
    public var environment: [String: String]
    public var workingDirectory: String?
    /// Folders searched before the user's own search path.
    public var searchFirst: [String]
    /// Start it as the user's terminal would: with the search path, proxy settings and wrappers they set up there.
    /// macOS: through the login shell, interactive. Windows: this process's own environment, its search path
    /// followed by the folders added to the system's and the user's since it started, no shell. False: this process's
    /// own environment.
    public var asInTerminal: Bool
    public var input: Data?
    /// Seconds after which the tool is stopped; nil for none.
    public var timeout: Double?
    public init(command: String, arguments: [String] = [], environment: [String: String] = [:], workingDirectory: String? = nil,
                searchFirst: [String] = [], asInTerminal: Bool = false, input: Data? = nil, timeout: Double? = nil) {
        self.command = command; self.arguments = arguments; self.environment = environment
        self.workingDirectory = workingDirectory; self.searchFirst = searchFirst; self.asInTerminal = asInTerminal
        self.input = input; self.timeout = timeout
    }
}

public struct ProcessResult: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        case exited(Int32)
        /// Stopped from outside: a signal on macOS, a termination on Windows.
        case stopped
        case timedOut
        /// It never started; the reason is the system's.
        case notStarted(String)
    }
    public var ending: Ending
    public var output: Data
    public var errorOutput: Data
    public init(ending: Ending, output: Data = Data(), errorOutput: Data = Data()) {
        self.ending = ending; self.output = output; self.errorOutput = errorOutput
    }
    public var succeeded: Bool { ending == .exited(0) }
    public var text: String { String(decoding: output, as: UTF8.self) }
}

public protocol ProcessRunner {
    /// Where the command is, by the rules `run` would start it with; nil when it is nowhere.
    func locate(_ command: String, searchFirst: [String], asInTerminal: Bool) -> String?
    /// Runs the tool to its end on a thread of its own and calls back on the engine. The cancellation stops the tool.
    func run(_ request: ProcessRequest, done: @escaping (ProcessResult) -> Void) -> Cancellation
}

/// Finding a command in a list of folders, the part of `locate` that is the same everywhere.
public enum CommandLookup {
    /// The first of `folders` that holds `command` under one of `extensions` ("" for the bare name; Windows passes
    /// PATHEXT's), as `exists` says. A command with a path separator is taken as a path and only checked.
    public static func find(_ command: String, in folders: [String], extensions: [String] = [""], separator: Character = "/",
                            exists: (String) -> Bool) -> String? {
        guard !command.isEmpty else { return nil }
        let hasExtension = extensions.contains { !$0.isEmpty && command.lowercased().hasSuffix($0.lowercased()) }
        let names = hasExtension ? [command] : extensions.map { command + $0 }
        if command.contains(separator) || command.contains("/") { return names.first(where: exists) }
        for folder in folders where !folder.isEmpty {
            let base = folder.hasSuffix(String(separator)) ? folder : folder + String(separator)
            if let found = names.lazy.map({ base + $0 }).first(where: exists) { return found }
        }
        return nil
    }

    /// A search-path variable as its folders, in order, without empty or repeated entries.
    public static func folders(_ path: String, separator: Character) -> [String] {
        var seen = Set<String>()
        return path.split(separator: separator).map(String.init).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

// MARK: the shell

public enum SettingsPage: String, Sendable, CaseIterable {
    case accessibility, inputMonitoring, microphone, speechRecognition, localNetwork, bluetooth, sound, loginItems
}

public protocol ShellServices {
    /// Opens a web address in the user's browser, a file in its application. False when the system refused.
    func open(_ url: URL) -> Bool
    /// Shows the file selected in the system's file manager.
    func reveal(_ path: String) -> Bool
    /// Opens the page of the system's settings where the user grants or changes that thing; false when this system
    /// has no such page.
    func openSettings(_ page: SettingsPage) -> Bool
}

// MARK: archives

public protocol Archive {
    /// Packs a folder (its contents, not the folder itself) into a zip file at `archive`.
    func pack(folder: String, into archive: String) throws
    /// Unpacks a zip file into `folder`, which is made if it is not there. An entry that would land outside the
    /// folder is an error and nothing of it is written.
    func unpack(_ archive: String, into folder: String) throws
}

public enum ArchivePaths {
    /// Whether an entry's name stays inside the folder it is unpacked into: relative, and no `..` that climbs out.
    public static func staysInside(_ entry: String) -> Bool {
        let name = entry.replacingOccurrences(of: "\\", with: "/")
        // An entry name inside an archive, not a path on this machine: a leading slash or a drive letter is refused.
        guard let first = name.first, first != "/", !name.contains(":") else { return false }
        var depth = 0
        for part in name.split(separator: "/") where part != "." {
            depth += part == ".." ? -1 : 1
            if depth < 0 { return false }
        }
        return true
    }
}

// MARK: secrets

public protocol SecretStore {
    /// The secret kept under the name, or nil when there is none (or the system would not give it).
    func read(_ name: String) -> Data?
    /// Keeps the secret; nil removes it. False when the system refused.
    func write(_ name: String, _ secret: Data?) -> Bool
}

// MARK: start at login

public enum LoginItemState: Equatable, Sendable {
    case off, on
    /// The app asked for it, and the user switched it off in the system's own list: the app does not turn it back on.
    case offBySystem
    /// This system or this build cannot say (an unpackaged build, for one).
    case unavailable
}

public protocol LoginItem {
    var state: LoginItemState { get }
    /// Asks for the app to start at login, or not. Returns the state afterwards.
    func set(_ on: Bool) -> LoginItemState
}

// MARK: what the app needs granted

public struct Requirement: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case granted, missing
        /// Not asked yet: asking shows the system's own question once.
        case notAsked
        /// Does not apply on this system.
        case notNeeded
    }
    /// A stable name the runtime and the page know it by ("accessibility", "microphone", …).
    public var id: String
    public var state: State
    /// Where the user grants it, when the system has a page for it.
    public var settings: SettingsPage?
    public init(id: String, state: State, settings: SettingsPage? = nil) { self.id = id; self.state = state; self.settings = settings }
}

public protocol Requirements {
    /// Every requirement of this system, in the order the page shows them.
    func all() -> [Requirement]
    /// Asks the system for one that was not asked yet; `done` on the engine with the state afterwards.
    func request(_ id: String, done: @escaping (Requirement.State) -> Void)
}

// MARK: the system's settings the app follows

public struct SystemSettings: Equatable, Sendable {
    public var reduceMotion: Bool
    public var lowPower: Bool
    public var darkAppearance: Bool
    /// The user's languages, most preferred first (BCP 47).
    public var languages: [String]
    public init(reduceMotion: Bool = false, lowPower: Bool = false, darkAppearance: Bool = false, languages: [String] = []) {
        self.reduceMotion = reduceMotion; self.lowPower = lowPower; self.darkAppearance = darkAppearance; self.languages = languages
    }
}

public protocol SystemSignals {
    var current: SystemSettings { get }
    /// Called on the engine whenever one of them changes.
    func onChange(_ changed: @escaping (SystemSettings) -> Void) -> Cancellation
}

// MARK: restarting

public protocol Relaunch {
    /// Arranges for the app to start again once this process has ended, then the caller quits. False when it could
    /// not be arranged (the caller then does not quit).
    func relaunchAfterExit() -> Bool
}

// MARK: speech

public enum SpeechToTextResult: Equatable, Sendable {
    case text(String)
    /// The system has no recogniser for the language, or the user did not allow it.
    case unavailable(String)
    case failed(String)
}

public protocol SpeechToText {
    /// The languages that can be transcribed now (BCP 47).
    func languages() -> [String]
    /// Transcribes an audio file; `done` on the engine. The cancellation gives the work up without a result.
    func transcribe(file: String, language: String, done: @escaping (SpeechToTextResult) -> Void) -> Cancellation
}

public protocol SpeechSynthesis {
    /// Reads the text aloud, replacing what was being read; `finished` on the engine when it ends or is stopped.
    func speak(_ text: String, language: String?, finished: @escaping () -> Void)
    func stop()
    var isSpeaking: Bool { get }
}
