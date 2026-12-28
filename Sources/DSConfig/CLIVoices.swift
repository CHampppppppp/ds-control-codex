import Foundation

/// AC-COVER B5: what only the App does with a voice file. `dsctl` hands the App a copy of the file in its inbox
/// (`ToolInbox`); the App never opens a path an Agent names.
package protocol CLIVoiceService {
    /// The inbox copy decoded to 48 kHz mono (at most `Assets.rawSeconds`); the copy is removed.
    func decodeInbox(_ name: String) throws -> [Float]
    /// Writes `assets/voice/<name>.wav` (48 kHz mono 16-bit) and checks it as a configuration that uses it is checked;
    /// its path. `replace`: an existing `<name>.wav` goes to the Trash once the new one is in place.
    func saveVoice(name: String, samples: [Float], replace: Bool) throws -> String
    /// A copy of a voice under another name (its extension kept), for `voice rename`; its path.
    func copyVoice(_ path: String, as name: String) throws -> String
    /// Removes a voice file this call wrote or has just replaced (no Trash).
    func removeVoice(_ path: String)
    func trashVoice(_ path: String) throws
    /// Plays a voice on the controller's speaker (USB or Bluetooth); its seconds, 0 when nothing played.
    func playVoice(_ path: String) -> Double
}

/// Why the App could not decode a handed file (its own errors are in DS Control's language, replies are English).
package enum CLIVoiceFailure: Error, Equatable {
    case notAudio
    /// Longer than Workshop takes (`Assets.rawSeconds`).
    case longerThan(Double)
}

/// A name a voice file may have (Workshop's rule): 1–40 characters, no leading dot or trailing space, no control
/// character and none of `/\:~*?"<>|`.
extension Assets {
    package static func voiceName(_ name: String) -> Bool {
        (1...40).contains(name.count) && !name.hasPrefix(".") && !name.hasSuffix(" ")
            && !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f || "/\\:~*?\"<>|".unicodeScalars.contains($0) })
    }
}

/// AC-COVER B5 (coverage.md §二 2): the voices an alarm says. A voice is a file in `assets/voice/` (one saved by
/// Workshop or `voice import`) or one of the App's own (`builtin:stand`). Commands name a voice by its file name
/// without the extension (`吃药`); replies use the same name. A voice file is not in the configuration, so it has no
/// version: a reply's `Undo:` is the command that takes it back.
package enum CLIVoices {
    static let commands: [CLICommand] = [
        .read("voices", "dsctl voices", most: 0) { c in list(c) },
        .act("voice import", "dsctl voice import <file> [--name N] [--from 1.5s] [--to 12s] [--replace]",
             options: ["--name", "--from", "--to", "--replace"], most: 1, handsFile: true) { c, done in try importVoice(c, done: done) },
        .act("voice rename", "dsctl voice rename <voice> <new name>", most: 2) { c, done in try rename(c, done: done) },
        .act("voice remove", "dsctl voice remove <voice>", most: 1) { c, done in try remove(c, done: done) },
        .read("try voice", "dsctl try voice <voice>", most: 1) { c in try tryVoice(c) },
    ]

    static let folder = "assets/voice/"

    // MARK: Names and files

    /// A voice as replies name it: `吃药`, `builtin:stand`, or a path outside `assets/voice/`.
    package static func name(_ path: String) -> String {
        guard path.hasPrefix(folder), !path.dropFirst(folder.count).contains("/") else { return path }
        return (String(path.dropFirst(folder.count)) as NSString).deletingPathExtension
    }

    struct Own { var name: String; var path: String; var seconds: Double? }
    /// The files in `assets/voice/` a configuration can use.
    static func own(_ assets: Assets = .shared) -> [Own] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: assets.root.appendingPathComponent(folder).path)) ?? []
        return names.sorted().compactMap { file in
            let path = folder + file
            // A dot file is one being written (`voice import --replace`).
            guard !file.hasPrefix("."), Assets.Kind.voice.extensions.contains((file as NSString).pathExtension.lowercased()),
                  (try? assets.file(path, .voice)) != nil else { return nil }
            return Own(name: (file as NSString).deletingPathExtension, path: path, seconds: seconds(path, assets))
        }
    }
    static func seconds(_ path: String, _ assets: Assets = .shared) -> Double? {
        guard !path.hasPrefix("builtin:"), let url = try? assets.file(path, .voice), let facts = AudioDecoding.decoder.facts(url),
              facts.sampleRate > 0 else { return nil }
        return Double(facts.frames) / facts.sampleRate
    }
    /// ` (3.2s)`, or nothing when the length is not known.
    static func length(_ path: String) -> String { seconds(path).map { " (" + secondsText($0) + ")" } ?? "" }
    static func secondsText(_ s: Double) -> String { String(format: "%.1fs", s) }

    /// The path of the voice a word names: `builtin:stand`, `stand`, `吃药`, `吃药.m4a`, `assets/voice/吃药.m4a`.
    package static func path(_ word: String, ownOnly: Bool = false) throws -> String {
        let mine = own()
        if let hit = mine.first(where: { $0.path == word || $0.name == word || $0.path == folder + word }) { return hit.path }
        if !ownOnly {
            let builtin = word.hasPrefix("builtin:") ? String(word.dropFirst(8)) : word
            if ReminderItem.builtinVoices.contains(builtin) { return "builtin:" + builtin }
        }
        if word.hasPrefix("assets/"), (try? Assets.shared.file(word, .voice)) != nil { return word }
        if ownOnly, word.hasPrefix("builtin:") || ReminderItem.builtinVoices.contains(word) {
            throw CLIProblem("BUILT_IN", subject: word, [L10n.t("cli.voice.builtIn.error", ["voice": word])])
        }
        var lines = [L10n.t("cli.voice.none.error", ["voice": word])]
        let names = mine.map(\.name) + (ownOnly ? [] : ReminderItem.builtinVoices.map { "builtin:" + $0 })
        if let near = CLISpell.nearest(word, in: names) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.voice.list.hint"))
        throw CLIProblem("NO_VOICE", subject: word, lines)
    }

    /// The alarms that say a voice (`r6 吃药`).
    static func users(_ path: String, in c: Configuration) -> [ReminderItem] {
        CLIAlarms.items(c).filter { $0.voices.contains { $0.path == path } }
    }
    static func usersText(_ list: [ReminderItem]) -> String { list.map { $0.id + " " + $0.name }.joined(separator: ", ") }

    /// `1.5s`, `800ms`, `12`: a bare number is seconds.
    static func time(_ text: String, option: String) throws -> Double {
        let t = text.lowercased()
        let value: Double? = t.hasSuffix("ms") ? Double(t.dropLast(2)).map { $0 / 1000 } : t.hasSuffix("s") ? Double(t.dropLast()) : Double(t)
        guard let value, value.isFinite, value >= 0, value <= Assets.rawSeconds else {
            throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.voice.time.error", ["option": option, "value": text, "high": Int(Assets.rawSeconds)])])
        }
        return value
    }

    /// Where there is sound: 10 ms windows louder than 5 % of the loudest (and than 0.003, a quiet room).
    package static func sound(_ samples: [Float], rate: Double = Assets.rate) -> (start: Double, end: Double)? {
        let window = Int(rate / 100)
        guard window > 0, !samples.isEmpty else { return nil }
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let threshold = max(peak * 0.05, 0.003)
        var first: Int?, last: Int?
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + window)
            if samples[index..<end].contains(where: { abs($0) > threshold }) { first = first ?? index; last = end }
            index = end
        }
        guard let first, let last else { return nil }
        return (Double(first) / rate, Double(last) / rate)
    }

    // MARK: Reading

    static func list(_ c: CLICall) -> CLIReply {
        let mine = own(), config = c.current
        var lines: [String] = [], rows: [[String]] = [], data: [[String: Any]] = []
        lines.append(mine.isEmpty ? L10n.t("cli.voice.noneOwn.status") : L10n.t("cli.voice.own.title", ["count": mine.count]))
        for voice in mine {
            let users = users(voice.path, in: config)
            rows.append([voice.name, voice.seconds.map(secondsText) ?? "?", users.isEmpty ? L10n.t("cli.voice.unused.status")
                         : L10n.t("cli.voice.usedBy.status", ["list": usersText(users)])])
            data.append(["name": voice.name, "path": voice.path, "seconds": voice.seconds as Any? ?? NSNull(), "alarms": users.map(\.id)])
        }
        lines += CLIText.columns(rows, indent: "  ")
        lines.append("")
        lines.append(L10n.t("cli.voice.builtIn.title"))
        var builtIn: [[String]] = []
        for kind in ReminderItem.builtinVoices {
            let users = users("builtin:" + kind, in: config)
            builtIn.append(["builtin:" + kind, users.isEmpty ? L10n.t("cli.voice.unused.status") : L10n.t("cli.voice.usedBy.status", ["list": usersText(users)])])
        }
        lines += CLIText.columns(builtIn, indent: "  ")
        lines.append("")
        lines.append(L10n.t("cli.voice.import.hint", ["command": "dsctl voice import <file> --name <name>"]))
        lines.append(L10n.t("cli.voice.say.hint", ["command": "say -o /tmp/voice.aiff \"…\""]))
        return CLIReply(lines: lines, data: ["voices": data, "builtIn": ReminderItem.builtinVoices.map { "builtin:" + $0 }])
    }

    // MARK: Writing a file

    static func importVoice(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard let file = c.rest.first else { throw CLIProblem.usage("voice import") }
        let given = c.args.values["--name"] ?? URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        let name = given.trimmingCharacters(in: .whitespaces)
        guard Assets.voiceName(name) else {
            throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.voice.badName.error", ["name": name]), L10n.t("cli.voice.badName.hint")])
        }
        let replace = c.args.flags.contains("--replace")
        let existing = own().first { $0.name == name }
        if let existing, !(replace && existing.path == folder + name + ".wav") {
            var lines = [L10n.t("cli.voice.taken.error", ["name": name])]
            lines.append(existing.path.hasSuffix(".wav") ? L10n.t("cli.voice.taken.hint", ["command": "--replace"])
                         : L10n.t("cli.voice.takenOther.hint", ["file": existing.path]))
            throw CLIProblem("TAKEN", subject: name, lines)
        }
        let from = try c.args.values["--from"].map { try time($0, option: "--from") }
        let to = try c.args.values["--to"].map { try time($0, option: "--to") }
        if let from, let to, to <= from { throw CLIProblem("BAD_VALUE", subject: c.args.values["--to"], [L10n.t("cli.voice.order.error")]) }
        let service = try c.service(CLIVoiceService.self, for: L10n.t("cli.voice.import.label"))
        guard let inbox = c.request.inbox else {
            throw CLIProblem("NO_FILE", subject: file, [L10n.t("cli.voice.notHanded.error", ["file": file]), L10n.t("cli.voice.notHanded.hint")])
        }
        let whole: [Float]
        do { whole = try service.decodeInbox(inbox) }
        catch let failure as ToolInbox.Failure {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t(failure.key, ["file": file, "size": ToolInbox.maxBytes / 1_000_000])])
        } catch CLIVoiceFailure.longerThan(let seconds) {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t("cli.voice.rawTooLong.error", ["file": file, "minutes": Int(seconds / 60)])])
        } catch {
            throw CLIProblem("BAD_FILE", subject: file, [L10n.t("cli.voice.unreadable.error", ["file": file])])
        }
        let rate = Assets.rate, total = Double(whole.count) / rate
        let a = Int(((from ?? 0) * rate).rounded()), b = min(whole.count, to.map { Int(($0 * rate).rounded()) } ?? whole.count)
        guard a < b else {
            throw CLIProblem("BAD_VALUE", subject: c.args.values["--from"], [L10n.t("cli.voice.pastEnd.error", ["length": secondsText(total)])])
        }
        let clip = Array(whole[a..<b]), seconds = Double(clip.count) / rate
        let span = sound(clip)
        guard seconds <= Assets.voiceSeconds else {
            var lines = [L10n.t("cli.voice.tooLong.error", ["length": secondsText(seconds), "limit": Int(Assets.voiceSeconds)])]
            let start = (from ?? 0) + (span?.start ?? 0)
            if let span { lines.append(L10n.t("cli.voice.soundAt.status", ["from": secondsText(start), "to": secondsText((from ?? 0) + span.end)])) }
            let cut = "--from " + secondsText(max(0, start - 0.1)) + " --to " + secondsText(min(total, max(0, start - 0.1) + Assets.voiceSeconds))
            lines.append(L10n.t("cli.voice.cut.hint", ["command": "dsctl voice import " + CLISpell.quoted(file) + " " + cut]))
            throw CLIProblem("TOO_LONG", subject: file, lines)
        }
        guard let span else { throw CLIProblem("SILENT", subject: file, [L10n.t("cli.voice.silent.error")]) }
        let path: String
        do { path = try service.saveVoice(name: name, samples: clip, replace: existing != nil) } catch {
            throw CLIProblem("NOT_SAVED", subject: name, [L10n.t("cli.voice.notSaved.error", ["name": name, "error": "\(error.localizedDescription)"])])
        }
        var lines = [L10n.t(existing == nil ? "cli.voice.saved.status" : "cli.voice.replaced.status", ["name": name, "length": secondsText(seconds), "path": path])]
        lines.append("  " + L10n.t("cli.voice.soundAt.status", ["from": secondsText(span.start), "to": secondsText(span.end)]))
        // More than half a second of quiet at either end: how to cut it off.
        if span.start > 0.5 || seconds - span.end > 0.5 {
            let base = from ?? 0
            let cut = "--from " + secondsText(base + max(0, span.start - 0.1)) + " --to " + secondsText(base + min(seconds, span.end + 0.1))
            lines.append("  " + L10n.t("cli.voice.trim.hint", ["command": "dsctl voice import " + CLISpell.quoted(file) + " --name " + CLISpell.quoted(name) + " --replace " + cut]))
        }
        let users = users(path, in: c.current)
        if !users.isEmpty { lines.append("  " + L10n.t("cli.voice.usedBy.status", ["list": usersText(users)])) }
        lines.append(L10n.t("cli.voice.use.hint", ["command": "dsctl alarm set <id> voice add " + CLISpell.quoted(name)]))
        lines.append(L10n.t("cli.voice.hear.hint", ["command": "dsctl try voice " + CLISpell.quoted(name)]))
        lines.append(existing == nil ? L10n.t("cli.undo.hint", ["command": "dsctl voice remove " + CLISpell.quoted(name)]) : L10n.t("cli.voice.oldInTrash.status"))
        done(CLIReply(lines: lines, data: ["name": name, "path": path, "seconds": seconds, "sound": ["start": span.start, "end": span.end],
                                           "replaced": existing != nil, "total": total]))
    }

    /// `voice rename 吃药 吃药提醒`: a copy under the new name, the alarms that say it moved to the copy (one change of
    /// the configuration), then the old file removed. If the change is not made, the copy goes and nothing moved.
    static func rename(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard c.rest.count == 2 else { throw CLIProblem.usage("voice rename") }
        let old = try path(c.rest[0], ownOnly: true), oldName = name(old)
        let new = c.rest[1].trimmingCharacters(in: .whitespaces)
        guard Assets.voiceName(new) else {
            throw CLIProblem("BAD_NAME", subject: new, [L10n.t("cli.voice.badName.error", ["name": new]), L10n.t("cli.voice.badName.hint")])
        }
        guard new != oldName else { throw CLIProblem("UNCHANGED", subject: new, [L10n.t("cli.unchanged.status")]) }
        guard !own().contains(where: { $0.name == new }) else {
            throw CLIProblem("TAKEN", subject: new, [L10n.t("cli.voice.taken.error", ["name": new]), L10n.t("cli.voice.renameTaken.hint")])
        }
        let service = try c.service(CLIVoiceService.self, for: L10n.t("cli.voice.rename.label"))
        let copy: String
        do { copy = try service.copyVoice(old, as: new) } catch {
            throw CLIProblem("NOT_SAVED", subject: new, [L10n.t("cli.voice.notSaved.error", ["name": new, "error": "\(error.localizedDescription)"])])
        }
        let head = L10n.t("cli.voice.renamed.status", ["old": oldName, "new": new])
        let undo = L10n.t("cli.undo.hint", ["command": "dsctl voice rename " + CLISpell.quoted(new) + " " + CLISpell.quoted(oldName)])
        let users = users(old, in: c.current)
        guard !users.isEmpty else {
            service.removeVoice(old)
            done(CLIReply(lines: [head, undo], data: ["old": old, "path": copy, "alarms": [String]()])); return
        }
        do {
            var draft = CLIDraft(c.current)
            let list = CLIAlarms.items(c.current).map { item -> ReminderItem in
                var item = item
                item.voices = item.voices.map { $0.path == old ? AlarmVoice(path: copy, enabled: $0.enabled) : $0 }
                return item
            }
            try CLIAlarms.write(list, changed: nil, &draft)
            try c.engine.finish(draft, check: false) { reply in
                guard reply.ok else { service.removeVoice(copy); done(reply); return }
                service.removeVoice(old)
                var out = reply
                // The version's own Undo would leave the alarms on a file that is gone: the rename back is the undo.
                if let last = out.lines.indices.last, out.lines[last].hasPrefix(L10n.t("cli.undo.hint", ["command": ""])) { out.lines.removeLast() }
                out.lines = [head] + out.lines.dropFirst() + [undo]
                out.data["old"] = old; out.data["path"] = copy; out.data["alarms"] = users.map(\.id)
                done(out)
            }
        } catch {
            service.removeVoice(copy)
            throw error
        }
    }

    static func remove(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard let word = c.rest.first else { throw CLIProblem.usage("voice remove") }
        let path = try path(word, ownOnly: true), name = name(path)
        let users = users(path, in: c.current)
        guard users.isEmpty else {
            throw CLIProblem("IN_USE", subject: name, [L10n.t("cli.voice.inUse.error", ["name": name, "list": usersText(users)]),
                L10n.t("cli.voice.inUse.hint", ["command": "dsctl alarm set " + users[0].id + " voice remove " + CLISpell.quoted(name)])])
        }
        let service = try c.service(CLIVoiceService.self, for: L10n.t("cli.voice.remove.label"))
        do { try service.trashVoice(path) } catch {
            throw CLIProblem("NOT_REMOVED", subject: name, [L10n.t("cli.voice.notRemoved.error", ["name": name, "error": "\(error.localizedDescription)"])])
        }
        done(CLIReply(lines: [L10n.t("cli.voice.removed.status", ["name": name]), L10n.t("cli.voice.removed.hint")], data: ["path": path]))
    }

    static func tryVoice(_ c: CLICall) throws -> CLIReply {
        guard let word = c.rest.first else { throw CLIProblem.usage("try voice") }
        let path = try path(word)
        let service = try c.service(CLIVoiceService.self, for: L10n.t("cli.voice.try.label"))
        let seconds = service.playVoice(path)
        guard seconds > 0 else {
            throw CLIProblem("NOT_PLAYED", subject: word, [L10n.t("cli.voice.notPlayed.error", ["voice": name(path)]), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        return CLIReply(lines: [L10n.t("cli.voice.played.status", ["voice": name(path), "length": secondsText(seconds)])],
                        data: ["path": path, "seconds": seconds])
    }
}
