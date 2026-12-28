// Workshop.swift — CFG-REMIND: the App side of Workshop's 语音剪辑 (voice editor).
//
// The App holds the audio; the page holds the edit list. Sources come from a file (picked or dropped — a drop's file is
// read from the drag pasteboard, so its bytes never cross the bridge) or from the microphone, each decoded to 48 kHz
// mono, at most `Assets.rawSeconds` / `Assets.rawBytes`. The page gets each source's summary, edits a list of segments,
// and sends it back to play or save. Saving renders the list, refuses anything over `Assets.voiceSeconds`, writes
// `assets/voice/<name>.wav` (48 kHz mono 16-bit) and checks it with `Assets.voice`, exactly as a configuration that binds
// it will be checked. The sources and the edit list are kept in `workshop/` beside the configuration — this Mac only,
// never in a shared Setup (maintainer 2026-11-24: only the file the controller plays is needed elsewhere) — so a voice
// saved here opens again as its pieces. One opened elsewhere opens as a single piece.

import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// The microphone, for Workshop.
package protocol WorkshopRecording: AnyObject {
    func start() throws
    /// What was recorded, 48 kHz mono.
    func stop() -> [Float]
    /// REC-LEVEL: the 10 ms peak cells (0–127) so far, from cell `from` on, for the live strip.
    func peaks(from: Int) -> [Int]
    /// The sound taken so far; nil when the recorder does not count it. A microphone may take seconds to open (the
    /// controller's over Bluetooth): time by the clock would put the live strip's bars that far behind its "now" line.
    var seconds: Double? { get }
    /// REC-LEVEL (F1): called once if the recording ends on its own.
    func watch(_ lost: @escaping (RecordingStop) -> Void)
}
extension WorkshopRecording {
    package func peaks(from: Int) -> [Int] { [] }
    package var seconds: Double? { nil }
    package func watch(_ lost: @escaping (RecordingStop) -> Void) {}
}

/// Before the app gives its microphone.
private final class NoMicrophone: WorkshopRecording {
    package func start() throws { throw WorkshopError(L10n.t("app.microphone.unavailable.error")) }
    package func stop() -> [Float] { [] }
}

package final class Workshop {
    package static let shared = Workshop()
    package init() {}
    package struct Source { var name: String; var samples: [Float] }
    package struct Port {
        /// The open panel's files.
        package var pick: () -> [URL]
        /// The files just dropped on the page.
        package var dropped: () -> [URL]
        /// Plays on the controller's speaker (USB or Bluetooth); its length, 0 when there is no controller.
        package var controller: ([Float]) -> Double
        package var controllerStop: () -> Void
        /// Plays on this computer: on the output with this id, or (nil) on the system's own; 0 when it cannot.
        package var computer: ([Float], String?) -> Double
        package var computerStop: () -> Void
        /// The outputs this computer has now. May take a while: not on the main thread.
        package var outputs: () -> [AudioOutputDevice]
        package var recorder: () -> WorkshopRecording
        /// A cancellable recording deadline, independent of the page remaining open.
        package var schedule: (TimeInterval, @escaping () -> Void) -> () -> Void = { seconds, action in
            let scheduled = AppEngine.loop.schedule(after: seconds, action)
            return { scheduled.cancel() }
        }
        package init(pick: @escaping () -> [URL], dropped: @escaping () -> [URL], controller: @escaping ([Float]) -> Double, controllerStop: @escaping () -> Void,
             computer: @escaping ([Float], String?) -> Double, computerStop: @escaping () -> Void,
             outputs: @escaping () -> [AudioOutputDevice] = { [] }, recorder: @escaping () -> WorkshopRecording) {
            self.pick = pick; self.dropped = dropped; self.controller = controller; self.controllerStop = controllerStop
            self.computer = computer; self.computerStop = computerStop; self.outputs = outputs; self.recorder = recorder
        }
    }
    /// At most this much audio is held at once (a few raw imports).
    package static let heldSeconds = 20 * 60.0
    package static let maxSegments = 200

    /// The app gives `shared` its own; until then there are no files, no sound and no microphone.
    package var port = Port(pick: { [] }, dropped: { [] }, controller: { _ in 0 }, controllerStop: {}, computer: { _, _ in 0 }, computerStop: {}, recorder: { NoMicrophone() })
    /// The folder `assets/` is in.
    package var root: () -> URL = { Assets.shared.root }
    package var log: (String) -> Void = { print($0) }
    package private(set) var sources: [String: Source] = [:]
    private var recording: WorkshopRecording?
    private var cancelRecordingDeadline: (() -> Void)?
    private var finishedRecording: Result<[String: Any]?, Error>?
    package private(set) var recordingSince: Date? { didSet { MicrophoneNeed.shared.set(.workshop, recordingSince != nil) } }   // MIC-GATE
    /// REC-LEVEL (F1): why the last recording ended on its own, until the page has fetched it.
    package private(set) var stoppedBy: RecordingStop?
    package var stops = RecordingStops.shared

    // MARK: Sources

    /// What the page knows of a source.
    package func describe(_ id: String) -> [String: Any] {
        guard let source = sources[id] else { return [:] }
        let summary = WorkshopAudio.summary(source.samples)
        return ["id": id, "name": source.name, "seconds": Double(source.samples.count) / WorkshopAudio.rate,
                "peak": summary.peak, "rms": summary.rms]
    }

    @discardableResult package func add(_ samples: [Float], name: String, id: String = Workshop.newID()) throws -> String {
        guard !samples.isEmpty else { throw WorkshopError(L10n.t("app.workshop.empty.error")) }
        guard Double(samples.count) / WorkshopAudio.rate <= Assets.rawSeconds else { throw WorkshopError(L10n.t("app.workshop.clipTooLong.error", ["minutes": Int(Assets.rawSeconds / 60)])) }
        guard Double(sources.filter { $0.key != id }.values.reduce(samples.count) { $0 + $1.samples.count }) / WorkshopAudio.rate <= Self.heldSeconds else {
            throw WorkshopError(L10n.t("app.workshop.full.error"))
        }
        sources[id] = Source(name: String(name.prefix(80)), samples: samples)
        return id
    }
    package static func newID() -> String { "s" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased() }

    /// `workshopImport`: the picked or dropped files, each a new source.
    package func importFiles(dropped: Bool) throws -> [[String: Any]] {
        let urls = dropped ? port.dropped() : port.pick()
        guard urls.count <= 8 else { throw WorkshopError(L10n.t("app.workshop.importCount.error")) }
        let decoded = try urls.map { (samples: try WorkshopAudio.decode($0), name: $0.deletingPathExtension().lastPathComponent) }
        guard Double(decoded.reduce(0) { $0 + $1.samples.count } + sources.values.reduce(0) { $0 + $1.samples.count }) / WorkshopAudio.rate <= Self.heldSeconds else {
            throw WorkshopError(L10n.t("app.workshop.full.error"))
        }
        var added: [String] = []
        for source in decoded { added.append(try add(source.samples, name: source.name)) }
        return added.map(describe)
    }

    // MARK: Recording

    package func startRecording() throws {
        guard recording == nil else { throw WorkshopError(L10n.t("app.workshop.recording.error")) }
        guard finishedRecording == nil else { throw WorkshopError(L10n.t("app.workshop.pendingRecording.error")) }
        guard Double(sources.values.reduce(0) { $0 + $1.samples.count }) / WorkshopAudio.rate + Assets.rawSeconds <= Self.heldSeconds else {
            throw WorkshopError(L10n.t("app.workshop.noSpace.error"))
        }
        let recorder = port.recorder()
        do { try recorder.start() } catch { stops.report(.workshop, RecordingStops.reason(starting: error)); throw error }
        recording = recorder; recordingSince = AppEngine.clock.wallNow; stoppedBy = nil
        recorder.watch { [weak self] reason in AppEngine.loop.post { self?.endOnItsOwn(reason) } }
        cancelRecordingDeadline = port.schedule(Assets.rawSeconds) { [weak self] in self?.endOnItsOwn(.timeout) }
    }
    /// F1: the length limit, or the microphone went away. What was recorded is kept for the page's next `stop`.
    package func endOnItsOwn(_ reason: RecordingStop) {
        guard recording != nil else { return }
        finishedRecording = Result { try self.stopRecording() }
        stoppedBy = reason
        stops.report(.workshop, reason)
    }
    /// The live strip: new cells from `from`, the seconds so far, and why it stopped if it stopped on its own.
    package func level(from: Int) -> [String: Any] {
        var answer: [String: Any] = ["peaks": recording?.peaks(from: from) ?? [], "seconds": recording?.seconds ?? recordingSince.map { AppEngine.clock.wallNow.timeIntervalSince($0) } ?? 0]
        if let stoppedBy { answer["stopped"] = stoppedBy.rawValue }
        return answer
    }
    /// The recording as a new source (nil when nothing was recording).
    package func stopRecording() throws -> [String: Any]? {
        if let finished = finishedRecording { finishedRecording = nil; stoppedBy = nil; return try finished.get() }
        guard let recorder = recording else { return nil }
        cancelRecordingDeadline?(); cancelRecordingDeadline = nil
        recording = nil; recordingSince = nil
        let samples = recorder.stop()
        let name = L10n.t("app.workshop.recording.name", ["time": { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: AppEngine.clock.wallNow) }()])
        return describe(try add(Array(samples.prefix(Int(Assets.rawSeconds * WorkshopAudio.rate))), name: name))
    }

    // MARK: Play, save, open

    private func duration(_ segments: [WorkshopAudio.Segment]) throws -> Double {
        guard segments.count <= Self.maxSegments else { throw WorkshopError(L10n.t("app.workshop.tooManySegments.error")) }
        guard segments.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end >= $0.start && $0.end <= Assets.rawSeconds && sources[$0.source] != nil }) else {
            throw WorkshopError(L10n.t("app.workshop.segmentRange.error"))
        }
        return WorkshopAudio.seconds(segments, sources: sources.mapValues(\.samples))
    }
    package func render(_ segments: [WorkshopAudio.Segment]) throws -> [Float] {
        guard try duration(segments) <= Self.heldSeconds else { throw WorkshopError(L10n.t("app.workshop.totalTooLong.error")) }
        return try WorkshopAudio.render(segments, sources: sources.mapValues(\.samples))
    }

    /// Where a voice is tried: the controller's speaker, the computer's own output, or one of its outputs. As the page
    /// writes it: `controller`, `computer`, `device:<id>`.
    package enum Output: Equatable {
        case controller, computer, device(String)
        package init?(_ text: String) {
            switch text {
            case "controller": self = .controller
            case "computer": self = .computer
            default:
                guard text.hasPrefix("device:"), (8...1024).contains(text.utf8.count) else { return nil }
                self = .device(String(text.dropFirst(7)))
            }
        }
        package var text: String { switch self { case .controller: "controller"; case .computer: "computer"; case .device(let id): "device:" + id } }
    }
    /// `workshopPlay`: the edit list (or the part `from`…`to` of it, in seconds) where the page asks, or on the
    /// computer's own output when that is not there; the answer says which.
    package func play(_ segments: [WorkshopAudio.Segment], from: Double?, to: Double?, on output: Output) throws -> (seconds: Double, output: String) {
        stop()
        let clip = try render(segments)
        guard [from, to].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= Self.heldSeconds }) else { throw WorkshopError(L10n.t("app.workshop.auditionRange.error")) }
        let a = max(0, min(clip.count, Int(((from ?? 0) * WorkshopAudio.rate).rounded())))
        let b = max(a, min(clip.count, to.map { Int(($0 * WorkshopAudio.rate).rounded()) } ?? clip.count))
        let part = Array(clip[a..<b])
        guard !part.isEmpty else { return (0, "none") }
        let there = switch output { case .controller: port.controller(part); case .device(let id): port.computer(part, id); case .computer: 0.0 }
        if there > 0 { return (there, output.text) }
        return (port.computer(part, nil), Output.computer.text)
    }
    package func stop() { port.controllerStop(); port.computerStop() }

    /// The rule is `Assets.voiceName` (DSConfig), so `dsctl voice import` names a voice the same way.
    package static func checkName(_ name: String) throws {
        guard Assets.voiceName(name) else { throw WorkshopError(L10n.t("app.workshop.name.error")) }
    }

    /// `workshopSave`: writes `assets/voice/<name>.wav` and its project. Refuses over 20 s, whatever the page showed.
    package func save(name: String, _ segments: [WorkshopAudio.Segment]) throws -> (path: String, seconds: Double, warning: String?) {
        try Self.checkName(name)
        let seconds = try duration(segments)
        guard seconds > 0 else { throw WorkshopError(L10n.t("app.workshop.nothingToSave.error")) }
        guard seconds <= Assets.voiceSeconds else {
            throw WorkshopError(L10n.t("app.workshop.tooLongToSave.error", ["seconds": String(format: "%.1f", seconds), "limit": String(format: "%.0f", Assets.voiceSeconds)]))
        }
        let clip = try render(segments)
        let root = root(), path = try Self.writeVoice(name: name, clip, root: root)
        var warning: String?
        do { try saveProject(name: name, voice: path, segments, root: root) }
        catch { warning = "剪辑工程未保存，重新打开时只能编辑最终语音：\(error)"; log("⚠️ \(warning!)") }
        return (path, seconds, warning)
    }

    /// Writes `assets/voice/<name>.wav` and checks it as a configuration that uses it is checked; its path.
    /// `backup`: an existing file is kept under that name beside it (for `dsctl voice import --replace` to put in the
    /// Trash), not overwritten.
    package static func writeVoice(name: String, _ clip: [Float], root: URL, backup: String? = nil) throws -> String {
        try checkName(name)
        let path = "assets/voice/\(name).wav"
        try Assets.checkText(path)
        let file = try checkedFile(root.appendingPathComponent(path), in: root, createParents: true)
        guard let backup, FileManager.default.fileExists(atPath: file.path) else {
            try WorkshopAudio.wav(clip).write(to: file, options: .atomic)
            do { _ = try Assets(root: root).voice(path) } catch {
                try? FileManager.default.removeItem(at: file)
                throw WorkshopError(L10n.t("app.workshop.assetCheck.error", ["error": error]))
            }
            return path
        }
        // The new one is checked before the old one moves, so a configuration that uses it never points at nothing.
        let fresh = try checkedFile(root.appendingPathComponent("assets/voice/.\(UUID().uuidString).wav"), in: root)
        try WorkshopAudio.wav(clip).write(to: fresh, options: .atomic)
        do { _ = try Assets(root: root).voice("assets/voice/" + fresh.lastPathComponent) } catch {
            try? FileManager.default.removeItem(at: fresh)
            throw WorkshopError(L10n.t("app.workshop.assetCheck.error", ["error": error]))
        }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: fresh, backupItemName: backup, options: .withoutDeletingBackupItem)
        return path
    }

    /// AC-COVER B5: a voice saved outside Workshop (`dsctl voice import`) opens as itself, not as an edit list made
    /// for an earlier file of that name.
    package static func forgetProject(_ name: String, root: URL) {
        guard let file = try? checkedFile(projectFile(root, name), in: root) else { return }
        try? FileManager.default.removeItem(at: file)
    }
    /// `dsctl voice rename`: the edit list goes with the voice (best effort; without it the voice opens as one piece).
    package static func copyProject(_ old: String, to new: String, voice: String, root: URL) {
        guard let from = try? checkedFile(projectFile(root, old), in: root), let data = try? Data(contentsOf: from),
              var project = try? JSONDecoder().decode(Project.self, from: data),
              let to = try? checkedFile(projectFile(root, new), in: root, createParents: true),
              !FileManager.default.fileExists(atPath: to.path) else { return }
        project.voice = voice
        try? JSONEncoder().encode(project).write(to: to, options: .atomic)
    }

    private struct Project: Codable {
        package var version = 1
        package var voice: String
        package var sources: [Piece]
        package var segments: [Cut]
        package struct Piece: Codable { var id: String; var name: String }
        package struct Cut: Codable { var source: String; var start: Double; var end: Double }
    }
    private static func folder(_ root: URL) -> URL { root.appendingPathComponent("workshop", isDirectory: true) }
    /// The edit list a voice was saved from, when this Mac made it.
    package static func projectVoice(_ name: String, root: URL) -> String? {
        guard let file = try? checkedFile(projectFile(root, name), in: root), let data = try? Data(contentsOf: file),
              let project = try? JSONDecoder().decode(Project.self, from: data) else { return nil }
        return project.voice
    }
    private static func projectFile(_ root: URL, _ name: String) -> URL { folder(root).appendingPathComponent("projects/\(name).json") }
    private static func sourceFile(_ root: URL, _ id: String) -> URL { folder(root).appendingPathComponent("sources/\(id).wav") }

    private func saveProject(name: String, voice: String, _ segments: [WorkshopAudio.Segment], root: URL) throws {
        let used = Array(Set(segments.map(\.source))).sorted()
        let projectFile = try Self.checkedFile(Self.projectFile(root, name), in: root, createParents: true)
        for id in used where !FileManager.default.fileExists(atPath: Self.sourceFile(root, id).path) {
            guard let source = sources[id] else { continue }
            let file = try Self.checkedFile(Self.sourceFile(root, id), in: root, createParents: true)
            try WorkshopAudio.wav(source.samples).write(to: file, options: .atomic)
        }
        let project = Project(voice: voice, sources: used.map { .init(id: $0, name: sources[$0]?.name ?? $0) },
                              segments: segments.map { .init(source: $0.source, start: $0.start, end: $0.end) })
        try JSONEncoder().encode(project).write(to: projectFile, options: .atomic)
    }

    /// `workshopOpen`: nil starts empty; a saved voice opens as its pieces when this Mac made it, else as one piece.
    package func open(_ path: String?) throws -> (name: String, sources: [[String: Any]], segments: [WorkshopAudio.Segment]) {
        let previousSources = sources
        do {
            sources = [:]
            guard let path else { return ("", [], []) }
            let root = root(), name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            // Check the public asset before consulting a local project with the same name.
            _ = try Assets(root: root).file(path, .voice)
            let projectFile = try Self.checkedFile(Self.projectFile(root, name), in: root)
            if let data = try? Data(contentsOf: projectFile), let project = try? JSONDecoder().decode(Project.self, from: data),
               project.version == 1, project.voice == path, project.sources.count <= Self.maxSegments,
               project.segments.count <= Self.maxSegments,
               project.sources.allSatisfy({ $0.id.range(of: "^s[a-f0-9]{12}$", options: .regularExpression) != nil }) {
                for piece in project.sources {
                    let file = try Self.checkedFile(Self.sourceFile(root, piece.id), in: root)
                    try add(WorkshopAudio.decode(file), name: piece.name, id: piece.id)
                }
                let segments = project.segments.map { WorkshopAudio.Segment(source: $0.source, start: $0.start, end: $0.end) }
                _ = try render(segments)
                return (name, project.sources.map { describe($0.id) }, segments)
            }
            let samples = try Assets(root: root).voice(path)
            let id = try add(samples, name: name)
            return (name, [describe(id)], [.init(source: id, start: 0, end: Double(samples.count) / WorkshopAudio.rate)])
        } catch {
            sources = previousSources
            throw error
        }
    }

    /// Validate every existing path component before either reading or writing local Workshop files.
    package static func checkedFile(_ file: URL, in root: URL, createParents: Bool = false) throws -> URL {
        let base = root.standardizedFileURL.pathComponents, parts = file.standardizedFileURL.pathComponents
        guard parts.starts(with: base), parts.count > base.count else { throw Assets.Failure.path(L10n.t("app.workshop.outsideFolder.error")) }
        var cursor = root
        for (index, part) in parts.dropFirst(base.count).enumerated() {
            cursor.appendPathComponent(part)
            let last = index == parts.count - base.count - 1
            func look() throws -> FileFacts? { do { return try Files.facts(cursor.path) } catch { throw Assets.Failure.unreadable } }
            var found = try look()
            if found == nil {
                if createParents && !last { try FileManager.default.createDirectory(at: cursor, withIntermediateDirectories: false) }
                else { continue }
                found = try look()
            }
            guard let found else { throw Assets.Failure.missing }
            guard found.kind != .link else { throw Assets.Failure.link }
            guard found.kind == (last ? .file : .folder), found.ownedByThisUser else { throw Assets.Failure.notFile }
        }
        return file
    }

    /// `workshopList`: the voices in `assets/voice/`, for the page to open or bind.
    package func list() -> [[String: Any]] {
        let root = root(), folder = root.appendingPathComponent("assets/voice")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().compactMap { file -> [String: Any]? in
            let ext = URL(fileURLWithPath: file).pathExtension.lowercased(), path = "assets/voice/" + file
            guard Assets.Kind.voice.extensions.contains(ext), let url = try? Assets(root: root).file(path, .voice),
                  let audio = AudioDecoding.decoder.facts(url) else { return nil }
            let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
            return ["path": path, "name": name, "seconds": audio.seconds,
                    "project": FileManager.default.fileExists(atPath: Self.projectFile(root, name).path)]
        }
    }
}
