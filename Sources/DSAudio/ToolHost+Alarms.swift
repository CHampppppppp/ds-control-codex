import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B5: `dsctl try alarm` plays an alarm through the App's own queue (its cue, a voice, its light), and
/// `dsctl alarm timer` runs a timer alarm's clock; `dsctl voice …` writes and plays the voice files. A file a command
/// hands over is read from the App's inbox (`ToolInbox`), never from a path an Agent names.
extension StoreToolHost: CLIAlarmService, CLIVoiceService {
    package func tryAlarm(_ id: String, voice: String?) -> Bool {
        guard Self.controller.free() else { return false }
        return Reminders.shared.test(id, voice: voice, at: AppEngine.clock.now)
    }

    package func alarmTimer(_ id: String, _ action: String) -> Double? {
        guard let action = ReminderPlan.TimerAction(rawValue: action), Reminders.shared.timer(id, action),
              let item = Reminders.shared.items.first(where: { $0.id == id }), case .after(let minutes, _) = item.rule else { return nil }
        let now = Reminders.shared.now()
        guard let timer = Reminders.shared.plan.timers[id] else { return Double(minutes * 60) }
        return timer.deadline.map { max(0, $0.timeIntervalSince(now)) } ?? timer.remaining
    }

    package func decodeInbox(_ name: String) throws -> [Float] {
        ToolInbox.sweep()
        let url = try ToolInbox.file(name)
        defer { ToolInbox.remove(name) }
        guard let facts = AudioDecoding.decoder.facts(url), facts.sampleRate > 0 else { throw CLIVoiceFailure.notAudio }
        guard facts.seconds <= Assets.rawSeconds else { throw CLIVoiceFailure.longerThan(Assets.rawSeconds) }
        do { return try WorkshopAudio.decode(url) } catch { throw CLIVoiceFailure.notAudio }
    }

    package func saveVoice(name: String, samples: [Float], replace: Bool) throws -> String {
        let root = Assets.shared.root, backup = name + " (old).wav"
        let path = try Workshop.writeVoice(name: name, samples, root: root, backup: replace ? backup : nil)
        let old = root.appendingPathComponent("assets/voice").appendingPathComponent(backup)
        if replace, FileManager.default.fileExists(atPath: old.path) { try? Files.recycle(old.path) }
        Workshop.forgetProject(name, root: root)
        return path
    }

    package func copyVoice(_ path: String, as name: String) throws -> String {
        try Workshop.checkName(name)
        let root = Assets.shared.root, source = try Assets.shared.file(path, .voice)
        let copy = "assets/voice/" + name + "." + source.pathExtension.lowercased()
        try Assets.checkText(copy)
        let target = try Workshop.checkedFile(root.appendingPathComponent(copy), in: root, createParents: true)
        try FileManager.default.copyItem(at: source, to: target)
        Workshop.copyProject(CLIVoices.name(path), to: name, voice: copy, root: root)
        return copy
    }

    package func removeVoice(_ path: String) {
        let root = Assets.shared.root, name = CLIVoices.name(path)
        guard let file = try? Assets.shared.file(path, .voice) else { return }
        try? FileManager.default.removeItem(at: file)
        if Workshop.projectVoice(name, root: root) == path { Workshop.forgetProject(name, root: root) }
    }

    package func trashVoice(_ path: String) throws {
        try Files.recycle(try Assets.shared.file(path, .voice).path)
    }

    package func playVoice(_ path: String) -> Double {
        guard Self.controller.free() else { return 0 }
        return ReminderSpeaker.current?.play(Reminder(id: "try-voice", label: CLIVoices.name(path), cue: "", voice: path)) ?? 0
    }
}
