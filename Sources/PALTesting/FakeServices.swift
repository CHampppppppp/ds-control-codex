// The system's services for tests (XP-116): each answers what the test told it to and keeps what it was asked.

import Foundation
import PAL

public final class FakeProcessRunner: ProcessRunner {
    /// Where each command is; a command not listed is nowhere.
    public var commands: [String: String] = [:]
    /// What a run answers, by request. The default: the command exists → exit 0 with no output; else not started.
    public var answer: ((ProcessRequest) -> ProcessResult)?
    /// When true a run does not finish until `finish` is called (to test cancelling and waiting).
    public var holds = false
    public private(set) var requests: [ProcessRequest] = []
    public private(set) var cancelled = 0
    private var pending: [(ProcessRequest, (ProcessResult) -> Void, Cancellation)] = []

    public init() {}

    public func locate(_ command: String, searchFirst: [String], asInTerminal: Bool) -> String? { commands[command] }

    public func run(_ request: ProcessRequest, done: @escaping (ProcessResult) -> Void) -> Cancellation {
        requests.append(request)
        var live = true
        let cancellation = Cancellation { [weak self] in if live { live = false; self?.cancelled += 1 } }
        let finish: (ProcessResult) -> Void = { result in if live { live = false; done(result) } }
        if holds { pending.append((request, finish, cancellation)) } else { finish(result(request)) }
        return cancellation
    }

    /// Ends the oldest held run, with the given result or the one `answer` gives.
    public func finish(_ result: ProcessResult? = nil) {
        guard !pending.isEmpty else { return }
        let (request, done, _) = pending.removeFirst()
        done(result ?? self.result(request))
    }

    private func result(_ request: ProcessRequest) -> ProcessResult {
        if let answer { return answer(request) }
        return commands[request.command] == nil ? ProcessResult(ending: .notStarted("not found: \(request.command)")) : ProcessResult(ending: .exited(0))
    }
}

public final class FakeShell: ShellServices {
    public private(set) var asked: [String] = []
    public var refuses = false
    /// Settings pages this system does not have.
    public var missingPages: Set<SettingsPage> = []
    public init() {}
    public func open(_ url: URL) -> Bool { asked.append("open \(url.absoluteString)"); return !refuses }
    public func reveal(_ path: String) -> Bool { asked.append("reveal \(path)"); return !refuses }
    public func openSettings(_ page: SettingsPage) -> Bool {
        asked.append("settings \(page.rawValue)")
        return !refuses && !missingPages.contains(page)
    }
}

/// An archive that keeps packed folders in memory: file names (relative) and contents. Real folders are read and
/// written through `files`, which a test fills and reads.
public final class FakeArchive: Archive {
    public struct Refused: Error, Equatable { public let entry: String; public init(entry: String) { self.entry = entry } }
    public struct Missing: Error, Equatable { public let path: String; public init(path: String) { self.path = path } }
    /// Folders as the test sees them: folder → (relative name → contents).
    public var files: [String: [String: Data]] = [:]
    public private(set) var archives: [String: [String: Data]] = [:]
    public init() {}
    public func pack(folder: String, into archive: String) throws {
        guard let contents = files[folder] else { throw Missing(path: folder) }
        archives[archive] = contents
    }
    public func unpack(_ archive: String, into folder: String) throws {
        guard let contents = archives[archive] else { throw Missing(path: archive) }
        if let bad = contents.keys.sorted().first(where: { !ArchivePaths.staysInside($0) }) { throw Refused(entry: bad) }
        files[folder, default: [:]].merge(contents) { _, new in new }
    }
    /// An archive made elsewhere, as a test's input.
    public func add(archive: String, _ contents: [String: Data]) { archives[archive] = contents }
}

public final class FakeSecretStore: SecretStore {
    public private(set) var secrets: [String: Data] = [:]
    public var refuses = false
    public init() {}
    public func read(_ name: String) -> Data? { refuses ? nil : secrets[name] }
    public func write(_ name: String, _ secret: Data?) -> Bool {
        guard !refuses else { return false }
        secrets[name] = secret
        return true
    }
}

public final class FakeLoginItem: LoginItem {
    public private(set) var state: LoginItemState
    public init(_ state: LoginItemState = .off) { self.state = state }
    public func set(_ on: Bool) -> LoginItemState {
        switch state {
        case .unavailable: break
        case .offBySystem: if !on { state = .off }      // asking again does not override the user's switch
        case .off, .on: state = on ? .on : .off
        }
        return state
    }
    /// The user switched it off (or back on) in the system's own list.
    public func userSwitched(on: Bool) { if state != .unavailable { state = on ? .on : .offBySystem } }
}

public final class FakeRequirements: Requirements {
    public var items: [Requirement]
    /// What the user answers when the system asks.
    public var grants = true
    public private(set) var requested: [String] = []
    public init(_ items: [Requirement]) { self.items = items }
    public func all() -> [Requirement] { items }
    public func request(_ id: String, done: @escaping (Requirement.State) -> Void) {
        requested.append(id)
        guard let index = items.firstIndex(where: { $0.id == id }) else { done(.notNeeded); return }
        if items[index].state == .notAsked { items[index].state = grants ? .granted : .missing }
        done(items[index].state)
    }
}

public final class FakeSystemSignals: SystemSignals {
    private let subscribers = Subscribers<SystemSettings>()
    public private(set) var current: SystemSettings
    public init(_ settings: SystemSettings = SystemSettings()) { current = settings }
    public func onChange(_ changed: @escaping (SystemSettings) -> Void) -> Cancellation { subscribers.add(changed) }
    /// The user changed something in the system's settings. Nothing is reported when nothing changed.
    public func set(_ settings: SystemSettings) {
        guard settings != current else { return }
        current = settings; subscribers.send(settings)
    }
}

public final class FakeRelaunch: Relaunch {
    public var works = true
    public private(set) var arranged = 0
    public init() {}
    public func relaunchAfterExit() -> Bool { if works { arranged += 1 }; return works }
}

public final class FakeSpeechToText: SpeechToText {
    public var available: [String]
    /// What each file says.
    public var transcripts: [String: String] = [:]
    public private(set) var asked: [(file: String, language: String)] = []
    public init(languages: [String] = ["zh-CN", "en-US"]) { available = languages }
    public func languages() -> [String] { available }
    public func transcribe(file: String, language: String, done: @escaping (SpeechToTextResult) -> Void) -> Cancellation {
        asked.append((file, language))
        guard available.contains(language) else { done(.unavailable(language)); return .none }
        done(transcripts[file].map { .text($0) } ?? .failed("no such file: \(file)"))
        return .none
    }
}

public final class FakeSpeechSynthesis: SpeechSynthesis {
    public private(set) var spoken: [String] = []
    private var finished: (() -> Void)?
    public init() {}
    public var isSpeaking: Bool { finished != nil }
    public func speak(_ text: String, language: String?, finished: @escaping () -> Void) {
        end()
        spoken.append(text); self.finished = finished
    }
    public func stop() { end() }
    /// The voice reached the end of the text.
    public func end() {
        let done = finished; finished = nil
        done?()
    }
}
