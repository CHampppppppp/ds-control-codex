import DSBase
import Foundation

/// AC-COVER B9 (coverage.md §二 6): 随手记, the notes the controller records. `dsctl memo` reads the folder, its notes,
/// their tags and the repositories a note can be raised to; the write commands change one note's text, title or tags,
/// take an Agent's change back, raise a note as an issue, and change where notes are kept.
///
/// Every command names a note by the id in its header (`20261127-210512`, its recording's), or by its file name.
/// Notes are files the user also edits, outside the configuration, so they have no configuration version: before
/// each change `dsctl` makes, the App keeps what the note said as a version of that note (`memo versions`), and
/// `Undo:` names `memo undo`. Only the App has the folder (`CLIMemoService`); `dsctl` alone answers `NEEDS_APP`.
///
/// A command's verb comes before the note (`memo write <note>`), as every other command's does.
package enum CLIMemo {
    static let commands: [CLICommand] = [
        .read("memo", "dsctl memo", readsFile: false) { c in try overview(c) },
        .read("memo notes", "dsctl memo notes [word] [--tag T] [--page N]", options: ["--tag", "--page"], readsFile: false) { c in try notes(c) },
        .read("memo note", "dsctl memo note <note> [--page N]", options: ["--page"], readsFile: false) { c in try note(c) },
        .read("memo tags", "dsctl memo tags", most: 0, readsFile: false) { c in try tags(c) },
        .read("memo versions", "dsctl memo versions <note>", most: 1, readsFile: false) { c in try versions(c) },
        .act("memo write", "dsctl memo write <note> --file <file|-> --unchanged-since <time> [--title T] [--tags a,b] [--drop <link>…] [--tidied [--page N]] [--check]",
             options: ["--file", "--unchanged-since", "--title", "--tags", "--drop", "--tidied", "--page", "--check"], most: 1, readsFile: false) { c, done in done(try write(c)) },
        .act("memo undo", "dsctl memo undo <note> [--drop <link>…] [--check]", options: ["--drop", "--check"], most: 1, readsFile: false) { c, done in
            done(try back(c, to: nil))
        },
        .act("memo restore", "dsctl memo restore <note> <version> [--drop <link>…] [--check]", options: ["--drop", "--check"], most: 2, readsFile: false) { c, done in
            guard c.rest.count == 2 else { throw CLIProblem.usage("memo restore") }
            guard let number = Int(c.rest[1].trimmingCharacters(in: CharacterSet(charactersIn: "#v"))), number > 0 else {
                throw CLIProblem("BAD_VALUE", subject: c.rest[1], [L10n.t("cli.memo.versionNumber.error", ["value": c.rest[1]]), CLIHelp.usageLine("memo restore")])
            }
            done(try back(c, to: number))
        },
        .act("memo tag add", "dsctl memo tag add <tag> --note <note> [--check]", options: ["--note", "--check"], most: 1, readsFile: false) { c, done in
            done(try tagAdd(c))
        },
        .act("memo tag remove", "dsctl memo tag remove <tag> [--note <note>] [--check]", options: ["--note", "--check"], most: 1, readsFile: false) { c, done in
            done(try tagRemove(c))
        },
        .act("memo tag rename", "dsctl memo tag rename <tag> <new name> [--check]", options: ["--check"], most: 2, readsFile: false) { c, done in
            done(try tagRename(c))
        },
        .act("memo raise", "dsctl memo raise <note> --to <repository>", options: ["--to"], most: 1, readsFile: false) { c, done in try raise(c, done: done) },
        .act("memo remove", "dsctl memo remove <note> [--check]", options: ["--check"], most: 1, readsFile: false) { c, done in done(try remove(c)) },
        .act("memo repo add", "dsctl memo repo add <link> [<link>…]", readsFile: false) { c, done in try repoAdd(c, done: done) },
        .act("memo repo remove", "dsctl memo repo remove <repository> [--check]", options: ["--check"], most: 1, readsFile: false) { c, done in
            done(try repoRemove(c))
        },
        .act("memo folder", "dsctl memo folder <path> [--check]", options: ["--check"], most: 1, readsFile: false) { c, done in done(try folder(c)) },
    ]

    static func service(_ c: CLICall) throws -> CLIMemoService { try c.service(CLIMemoService.self, for: L10n.t("cli.memo.what.label")) }

    /// The verbs that come before the note, for a call that puts one after it (`memo note <id> write`, as coverage.md
    /// first wrote it).
    static let verbs = ["write": "memo write", "undo": "memo undo", "restore": "memo restore", "versions": "memo versions",
                        "raise": "memo raise", "remove": "memo remove", "trash": "memo remove", "tag": "memo tag add"]

    /// M4: words an Agent reaches for, and the command that does it.
    static let insteadOf = ["show": "dsctl memo note <note>", "read": "dsctl memo note <note>", "open": "dsctl memo note <note>",
                            "list": "dsctl memo notes", "ls": "dsctl memo notes", "find": "dsctl memo notes <word>", "search": "dsctl memo notes <word>",
                            "edit": "dsctl memo write <note> …", "delete": "dsctl memo remove <note>", "trash": "dsctl memo remove <note>",
                            "issue": "dsctl memo raise <note> --to <repository>", "report": "dsctl memo raise <note> --to <repository>",
                            "repos": "dsctl memo", "repositories": "dsctl memo"]
    /// M4: a note is the user's (recorded or typed on the controller); dsctl reads, changes and raises it, never makes one.
    static let made: Set<String> = ["new", "add", "create", "record", "make"]

    // MARK: Names

    /// The note a word names: its id, else its file name (with or without `.md`).
    static func find(_ word: String, in notes: [CLIMemoNote]) throws -> CLIMemoNote {
        let byID = notes.filter { $0.note.id == word }
        if byID.count > 1 {
            throw CLIProblem("AMBIGUOUS", subject: word, [L10n.t("cli.memo.sameID.error", ["id": word, "names": byID.map(\.name).joined(separator: ", ")]),
                                                         L10n.t("cli.memo.byFile.hint", ["command": "dsctl memo note " + CLISpell.quoted(byID[0].name)])])
        }
        if let one = byID.first ?? notes.first(where: { $0.name == word || $0.name == word + ".md" }) { return one }
        let near = notes.filter { $0.handle.contains(word) || $0.name.localizedCaseInsensitiveContains(word) || $0.note.title.localizedCaseInsensitiveContains(word) }
        var lines = [L10n.t("cli.memo.noNote.error", ["note": word])]
        if !near.isEmpty { lines.append(L10n.t("cli.memo.near.hint", ["notes": near.prefix(3).map { $0.handle + " " + $0.note.title }.joined(separator: " · ")])) }
        lines.append(L10n.t("cli.memo.search.hint"))
        throw CLIProblem("NO_NOTE", subject: word, lines)
    }
    static func note(_ c: CLICall, _ word: String?) throws -> (CLIMemoService, CLIMemoNote) {
        guard let word else { throw CLIProblem.usage(c.command.name) }
        let memo = try service(c)
        return (memo, try find(word, in: memo.memoNotes))
    }

    /// Short names for the repositories: `feedback` for the built-in one, else the path (`team/app`), with the host when two share it.
    static func handles(_ repositories: [CLIMemoRepository]) -> [(CLIMemoRepository, String)] {
        repositories.map { r in
            if r.builtIn { return (r, "feedback") }
            let shared = repositories.filter { !$0.builtIn && $0.path == r.path }.count > 1
            return (r, shared ? r.host + "/" + r.path : r.path)
        }
    }
    static func repository(_ word: String, in state: CLIMemoState) throws -> CLIMemoRepository {
        let named = handles(state.repositories)
        let plain = word.replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let hit = named.first(where: { $0.1 == word || $0.0.id == word || $0.0.host + "/" + $0.0.path == plain }) { return hit.0 }
        let paths = named.filter { $0.0.path == plain }
        if paths.count == 1 { return paths[0].0 }
        var lines = [L10n.t("cli.memo.noRepository.error", ["repository": word])]
        lines.append(named.isEmpty ? L10n.t("cli.memo.noRepositories.hint", ["command": "dsctl memo repo add <link>"])
                                   : L10n.t("cli.memo.repositories.hint", ["names": named.map(\.1).joined(separator: " · ")]))
        throw CLIProblem("NO_REPOSITORY", subject: word, lines)
    }

    // MARK: Times

    /// `2026-11-27T21:08:40.123`, in this computer's time zone: what `--unchanged-since` takes back.
    static func changed(_ ms: Double, _ c: CLICall) -> String {
        let (at, rest) = parts(ms, c)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%03d", at.year!, at.month!, at.day!, at.hour!, at.minute!, at.second!, rest)
    }
    /// Also without the fraction, or as milliseconds since 1970. A time that zone's clocks never showed is none.
    static func since(_ text: String, _ c: CLICall) -> Double? {
        if let ms = Double(text), ms > 0 { return ms.rounded() }
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/([0-9]+)[\-\/]([0-9]+)[\-\/]([0-9]+)T([0-9]+):([0-9]+):([0-9]+)(?:\.([0-9]+))?/#) else { return nil }
        let (_, year, month, day, hour, minute, second, fraction) = match.output
        guard let y = Int(year), (1...9999).contains(y), let mo = Int(month), let d = Int(day), (1...31).contains(d), let h = Int(hour), let mi = Int(minute), let s = Int(second),
              (1...12).contains(mo), (0...23).contains(h), (0...59).contains(mi), (0...59).contains(s) else { return nil }
        let asked = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s), calendar = clock(c)
        guard var date = calendar.date(from: asked), calendar.dateComponents(fields, from: date) == asked else { return nil }
        // An hour the clocks showed twice: its second time.
        let zone = calendar.timeZone, back = zone.secondsFromGMT(for: date) - zone.secondsFromGMT(for: date.addingTimeInterval(3 * 3600))
        if back > 0, case let again = date.addingTimeInterval(Double(back)), calendar.dateComponents(fields, from: again) == asked { date = again }
        let rest = fraction.map { Double($0.prefix(3).padding(toLength: 3, withPad: "0", startingAt: 0))! } ?? 0
        return (date.timeIntervalSince1970 * 1000).rounded() + rest
    }
    /// `11-27 21:05`.
    static func when(_ date: Date?, _ c: CLICall) -> String {
        guard let date else { return "-" }
        let (at, _) = parts(date.timeIntervalSince1970 * 1000, c)
        return String(format: "%02d-%02d %02d:%02d", at.month!, at.day!, at.hour!, at.minute!)
    }
    // The calendar's numbers and no DateFormatter: on Windows Foundation crashes in one that is given one of about a hundred
    // time zones, Etc/UTC and Asia/Kolkata among them.
    private static let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    private static func clock(_ c: CLICall) -> Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = c.calendar.timeZone; return calendar
    }
    /// To the nearest millisecond: the time on the clock and the milliseconds after its second.
    private static func parts(_ ms: Double, _ c: CLICall) -> (DateComponents, Int) {
        let ms = ms.rounded(), second = (ms / 1000).rounded(.down)
        return (clock(c).dateComponents(fields, from: Date(timeIntervalSince1970: second)), Int(ms - second * 1000))
    }
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 60 ? "\(s / 60)m\(String(format: "%02d", s % 60))s" : "\(s)s"
    }
    static func tagList(_ tags: [String]) -> String { tags.isEmpty ? L10n.t("cli.memo.noTags.label") : tags.joined(separator: ", ") }

    // MARK: Reading

    /// `memo`: the folder, the repositories, the tags, the newest notes.
    static func overview(_ c: CLICall) throws -> CLIReply {
        if let word = c.rest.first {
            // M4: `memo help` is the module's help (the error below used to send there, and it was no command).
            if word == "help" { return CLIHelp.help("memo") }
            let names = CLICommands.all.filter { $0.path.first == "memo" && $0.path.count > 1 }.map { $0.path.dropFirst().joined(separator: " ") }
            var lines = [L10n.t("cli.memo.noCommand.error", ["word": word])]
            // M4: a group's first word (`memo repo`, `memo tag`) names its commands, not itself again.
            let group = names.filter { $0.hasPrefix(word + " ") }.map { "dsctl memo " + $0 }
            if !group.isEmpty { lines.append(L10n.t("cli.nearest.hint", ["name": group.joined(separator: " · ")])) }
            else if let instead = insteadOf[word] { lines.append(L10n.t("cli.nearest.hint", ["name": instead])) }
            else if made.contains(word) { lines.append(L10n.t("cli.memo.madeByUser.hint")) }
            else if let near = CLISpell.nearest(word, in: Array(Set(names.map { String($0.split(separator: " ")[0]) }))) {
                lines.append(L10n.t("cli.nearest.hint", ["name": "memo " + near]))
            }
            lines.append(L10n.t("cli.memo.commands.hint", ["commands": names.joined(separator: " · ")]))
            throw CLIProblem("NO_COMMAND", subject: word, lines)
        }
        let memo = try service(c), state = memo.memoState, notes = memo.memoNotes
        let counts = tagCounts(notes)
        var lines = [L10n.t("cli.memo.overview.title", ["count": notes.count, "folder": CLIMemo.shortened(state.folder), "tags": counts.count])]
        let named = handles(state.repositories)
        if named.isEmpty {
            lines.append(L10n.t("cli.memo.repositoriesNone.status"))
        } else {
            lines.append(L10n.t("cli.memo.repositories.status"))
            lines += CLIText.columns(named.map { r, name in
                [name, r.label, r.builtIn ? L10n.t("cli.memo.builtIn.status") : ""]
            }, indent: "  ")
        }
        if !state.feedback { lines.append(L10n.t("cli.memo.feedbackHidden.status", ["command": "dsctl set memo-feedback on"])) }
        if !state.raising.isEmpty { lines.append(L10n.t("cli.memo.raising.status", ["notes": state.raising.joined(separator: ", ")])) }
        if !counts.isEmpty {
            let shown = counts.prefix(5).map { "\($0.tag) \($0.count)" }.joined(separator: " · ")
            lines.append(L10n.t("cli.memo.tags.status", ["tags": shown]) + (counts.count > 5 ? " · " + L10n.t("cli.memo.tagsMore.hint", ["count": counts.count - 5]) : ""))
        }
        if !notes.isEmpty {
            lines.append(L10n.t("cli.memo.newest.status"))
            lines += CLIText.columns(notes.prefix(3).map { [$0.handle, when($0.note.time, c), $0.note.title] }, indent: "  ")
        }
        lines.append(L10n.t("cli.memo.next.hint", ["commands": "dsctl memo notes [word] [--tag T] · dsctl memo note <note> · dsctl memo repo add <link>"]))
        return CLIReply(lines: lines, data: ["folder": state.folder, "notes": notes.count, "feedback": state.feedback,
                                             "repositories": named.map { r, name in ["name": name, "kind": r.kind, "host": r.host, "path": r.path, "builtIn": r.builtIn] },
                                             "tags": counts.map { ["tag": $0.tag, "notes": $0.count] }])
    }
    static func tagCounts(_ notes: [CLIMemoNote]) -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for note in notes { for tag in Set(note.note.tags) { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }
    static func shortened(_ path: String) -> String {
        let home = Paths.home
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// `memo notes [word] [--tag T]`: newest first, a page at a time.
    static func notes(_ c: CLICall) throws -> CLIReply {
        let memo = try service(c), word = c.text, tag = c.args.values["--tag"]
        var notes = memo.memoNotes
        if let tag { notes = notes.filter { $0.note.tags.contains(tag) } }
        if !word.isEmpty {
            notes = notes.filter { n in
                [n.handle, n.name, n.note.title, n.note.text].contains { $0.localizedCaseInsensitiveContains(word) } || n.note.tags.contains { $0.localizedCaseInsensitiveContains(word) }
            }
        }
        guard !notes.isEmpty else {
            var lines = [L10n.t("cli.memo.notesNone.status")]
            if tag != nil || !word.isEmpty { lines.append(L10n.t("cli.memo.notesAll.hint", ["command": "dsctl memo notes"])) }
            return CLIReply(lines: lines, data: ["notes": [Any]()])
        }
        let command = "dsctl memo notes" + (tag.map { " --tag " + CLISpell.quoted($0) } ?? "")
        let page = CLIText.page(notes, page: c.args.page, command: command + (word.isEmpty ? "" : " " + CLISpell.quoted(word)))
        var lines = [L10n.t("cli.memo.notes.title", ["count": notes.count])]
        lines += CLIText.columns(page.items.map { n in
            [n.handle, when(n.note.time, c), cut(n.note.title, 36), n.note.tags.joined(separator: ", ")]
        }, indent: "  ")
        if let footer = page.footer { lines.append(footer) }
        lines.append(L10n.t("cli.memo.read.hint"))
        return CLIReply(lines: lines, data: ["notes": page.items.map(json)])
    }
    static func cut(_ text: String, _ width: Int) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        guard CLIText.width(one) > width else { return one }
        var out = ""
        for ch in one { if CLIText.width(out + String(ch)) > width - 1 { break }; out.append(ch) }
        return out + "…"
    }
    static func json(_ n: CLIMemoNote) -> [String: Any] {
        ["note": n.handle, "id": n.note.id.map { $0 as Any } ?? NSNull(), "file": n.name, "title": n.note.title, "tags": n.note.tags,
         "time": n.note.time.map { $0.timeIntervalSince1970 * 1000 as Any } ?? NSNull(), "modified": n.modified,
         "characters": MemoNote.characters(n.note.text), "links": MemoNote.files(in: n.note.text), "issues": n.note.issues]
    }

    static let pageLines = 400

    /// `memo note <note>`: the header, the links, the whole text, and how to write it back.
    static func note(_ c: CLICall) throws -> CLIReply {
        if c.rest.count > 1, let right = verbs[c.rest[1].lowercased()] {
            let note = CLISpell.quoted(c.rest[0])
            let said = right == "memo tag add" ? "dsctl memo tag add <tag> --note " + note : "dsctl " + right + " " + note
            throw CLIProblem("USAGE", subject: c.rest[1], [L10n.t("cli.memo.verbFirst.error", ["verb": c.rest[1]]),
                                                            L10n.t("cli.memo.sayItAs.hint", ["command": said]), CLIHelp.usageLine(right)])
        }
        try c.most(1)
        let (memo, n) = try note(c, c.rest.first)
        let m = n.note, links = MemoNote.files(in: m.text)
        var head = [L10n.t("cli.memo.note.title", ["note": n.handle]), L10n.t("cli.memo.noteTitle.status", ["title": m.title])
                    + (m.defaultTitle ? " " + L10n.t("cli.memo.defaultTitle.label") : "")]
        head.append(m.seconds > 0 ? L10n.t("cli.memo.recorded.status", ["length": duration(m.seconds)]) : L10n.t("cli.memo.typed.status"))
        head.append(L10n.t("cli.memo.noteTags.status", ["tags": tagList(m.tags)]))
        var lines = [head.joined(separator: " · ")]
        lines.append(L10n.t("cli.memo.file.status", ["file": n.name, "changed": changed(n.modified, c)]))
        lines.append(m.issues.isEmpty ? L10n.t("cli.memo.notRaised.status") : L10n.t("cli.memo.raised.status", ["links": m.issues.joined(separator: " · ")]))
        if !links.isEmpty {
            let there = memo.memoStored(links)
            lines.append(L10n.t("cli.memo.links.status", ["links": links.map { there.contains($0) ? $0 : $0 + " " + L10n.t("cli.memo.missing.label") }.joined(separator: ", ")]))
        }
        // MT-01: the long route's tidy job reads the pages of its draft (about 3,000 characters each), not lines.
        let draft = CLIMemoTidy.job(c, n).flatMap { job in job.pages.map { (job: job, pages: $0) } }
        let body = m.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let pages = draft?.pages.count ?? max(1, (body.count + pageLines - 1) / pageLines), number = min(max(1, c.args.page ?? 1), pages)
        let shown = draft.map { $0.pages[number - 1].split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
            ?? Array(body[min((number - 1) * pageLines, body.count)..<min(number * pageLines, body.count)])
        lines.append(L10n.t("cli.memo.textStart.status", ["characters": MemoNote.characters(m.text), "paragraphs": MemoNote.paragraphs(m.text)])
                     + (pages > 1 ? " · " + L10n.t("cli.memo.textPage.status", ["page": number, "pages": pages]) : ""))
        lines += shown
        lines.append(L10n.t("cli.memo.textEnd.status"))
        let since = changed(n.modified, c)
        if let draft {
            let missing = draft.job.missing
            lines.append(L10n.t("cli.memo.tidy.draft.status", ["written": draft.job.written.count, "pages": pages,
                                                                 "missing": missing.isEmpty ? "-" : missing.map(String.init).joined(separator: ", ")]))
            lines.append(L10n.t("cli.memo.tidy.writePage.hint", ["command": "dsctl memo write \(CLISpell.quoted(n.handle)) --page \(number) --file - --unchanged-since \(since) --tidied"]))
            if let next = missing.first(where: { $0 != number }) {
                lines.append(L10n.t("cli.page.next.hint", ["command": "dsctl memo note \(CLISpell.quoted(n.handle)) --page \(next)"]))
            }
        } else {
            if number < pages { lines.append(L10n.t("cli.page.next.hint", ["command": "dsctl memo note \(CLISpell.quoted(n.handle)) --page \(number + 1)"])) }
            lines.append(L10n.t("cli.memo.writeBack.hint", ["command": "dsctl memo write \(CLISpell.quoted(n.handle)) "
                // A tidy job copies this line: without `--tidied` its write is not its answer (Codex with a small model, 2026-12-23).
                + (CLIMemoTidy.job(c, n) == nil ? "--file <file|-> --unchanged-since \(since)" : "--file - --unchanged-since \(since) --tidied")]))
        }
        var data = json(n)
        data["text"] = draft.map { $0.pages[number - 1] } ?? m.text; data["changed"] = since; data["defaultTitle"] = m.defaultTitle; data["seconds"] = m.seconds
        if let draft { data["page"] = number; data["pages"] = pages; data["missing"] = draft.job.missing }
        return CLIReply(lines: lines, data: data)
    }

    /// `memo tags`: every tag, with how many notes have it.
    static func tags(_ c: CLICall) throws -> CLIReply {
        let counts = tagCounts(try service(c).memoNotes)
        guard !counts.isEmpty else { return CLIReply(lines: [L10n.t("cli.memo.tagsNone.status")], data: ["tags": [Any]()]) }
        var lines = [L10n.t("cli.memo.tagsAll.title", ["count": counts.count])]
        lines += CLIText.columns(counts.map { [$0.tag, L10n.t("cli.memo.tagNotes.status", ["count": $0.count])] }, indent: "  ")
        lines.append(L10n.t("cli.memo.tagsNext.hint", ["commands": "dsctl memo notes --tag <tag> · dsctl memo tag rename <tag> <new name>"]))
        return CLIReply(lines: lines, data: ["tags": counts.map { ["tag": $0.tag, "notes": $0.count] }])
    }

    /// `memo versions <note>`: what it said before each change `dsctl` made, and now.
    static func versions(_ c: CLICall) throws -> CLIReply {
        let (memo, n) = try note(c, c.rest.first)
        let kept = n.note.id.map(memo.memoVersions) ?? []
        guard !kept.isEmpty else {
            return CLIReply(lines: [L10n.t("cli.memo.versionsNone.status", ["note": n.handle])], data: ["versions": [Any]()])
        }
        var lines = [L10n.t("cli.memo.versions.title", ["note": n.handle, "title": n.note.title, "count": kept.count, "most": 20])]
        var rows = kept.map { v in
            ["#\(v.number)", when(v.saved, c), cut(v.note.title, 30), L10n.t("cli.memo.characters.label", ["count": MemoNote.characters(v.note.text)]),
             v.number == kept[0].number ? L10n.t("cli.memo.firstVersion.label") : ""]
        }
        rows.append([L10n.t("cli.memo.now.label"), when(Date(timeIntervalSince1970: n.modified / 1000), c), cut(n.note.title, 30),
                     L10n.t("cli.memo.characters.label", ["count": MemoNote.characters(n.note.text)]), ""])
        lines += CLIText.columns(rows, indent: "  ")
        lines.append(L10n.t("cli.memo.versionsNext.hint", ["restore": "dsctl memo restore \(CLISpell.quoted(n.handle)) <version>",
                                                            "undo": "dsctl memo undo " + CLISpell.quoted(n.handle)]))
        return CLIReply(lines: lines, data: ["versions": kept.map { ["version": $0.number, "saved": $0.saved.timeIntervalSince1970 * 1000, "title": $0.note.title,
                                                                    "tags": $0.note.tags, "characters": MemoNote.characters($0.note.text)] }])
    }

    // MARK: Writing a note

    /// One note's new title, tags and text, written through the App: the change in words, refused when it would lose a
    /// stored file nobody named in `--drop`.
    static func commit(_ c: CLICall, _ memo: CLIMemoService, _ n: CLIMemoNote, title: String? = nil, tags: [String]? = nil, text: String? = nil,
                       since: Double? = nil, said: [String] = [], undo: String? = nil) throws -> CLIReply {
        let m = n.note, title = title ?? m.title, tags = tags ?? m.tags, text = text ?? m.text
        let before = MemoNote.files(in: m.text), after = MemoNote.files(in: text)
        let dropped = before.filter { !after.contains($0) }, named = Set((c.args.values["--drop"] ?? "").split(separator: " ").map(String.init))
        let unnamed = dropped.filter { !named.contains($0) }
        if !unnamed.isEmpty {
            throw CLIProblem("LINKS", subject: unnamed[0], [L10n.t("cli.memo.drops.error", ["count": unnamed.count, "links": unnamed.joined(separator: ", ")]),
                                                           L10n.t("cli.memo.drops.hint", ["links": unnamed.joined(separator: " ")])])
        }
        guard title != m.title || tags != m.tags || text != m.text else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        var change: [String] = []
        if title != m.title { change.append(L10n.t("cli.memo.titleChange.status", ["was": m.title, "now": title])) }
        if tags != m.tags { change.append(L10n.t("cli.memo.tagsChange.status", ["was": tagList(m.tags), "now": tagList(tags)])) }
        var lines = [L10n.t("cli.memo.changeNote.status", ["note": n.handle]) + (change.isEmpty ? "" : " " + change.joined(separator: " · "))]
        if text != m.text {
            var parts = [L10n.t("cli.memo.textChange.status", ["was": MemoNote.characters(m.text), "now": MemoNote.characters(text),
                                                                 "wasParagraphs": MemoNote.paragraphs(m.text), "nowParagraphs": MemoNote.paragraphs(text)])]
            let kept = before.filter(after.contains)
            if !kept.isEmpty { parts.append(L10n.t("cli.memo.keptLinks.status", ["links": kept.joined(separator: ", ")])) }
            if !dropped.isEmpty { parts.append(L10n.t("cli.memo.droppedLinks.status", ["links": dropped.joined(separator: ", ")])) }
            lines.append(parts.joined(separator: " · "))
            let added = after.filter { !before.contains($0) }, there = memo.memoStored(added)
            let gone = added.filter { !there.contains($0) }
            if !gone.isEmpty { lines.append(L10n.t("cli.memo.notThere.status", ["links": gone.joined(separator: ", ")])) }
        }
        lines += said
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status")] + lines.map { "  " + $0 }, data: ["changes": lines]) }
        let written: CLIMemoWritten
        do { written = try memo.memoWrite(n.name, title: title, tags: tags, text: text, unchangedSince: since ?? n.modified) }
        catch let conflict as CLIMemoConflict { throw changedMeanwhile(n, conflict.modified, since ?? n.modified, c) }
        if written.note.name != n.name {
            lines.append(L10n.t("cli.memo.renamed.status", ["was": n.name, "now": written.note.name]))
        }
        if let version = written.version { lines.append(L10n.t("cli.memo.before.status", ["version": version])) }
        return CLIReply(lines: [L10n.t("cli.memo.changed.status")] + lines.map { "  " + $0 }
                        + [L10n.t("cli.undo.hint", ["command": undo ?? "dsctl memo undo " + CLISpell.quoted(written.note.handle)])],
                        data: ["note": written.note.handle, "file": written.note.name, "changed": changed(written.note.modified, c),
                               "version": written.version.map { $0 as Any } ?? NSNull(), "changes": lines])
    }
    static func changedMeanwhile(_ n: CLIMemoNote, _ now: Double, _ read: Double, _ c: CLICall) -> CLIProblem {
        CLIProblem("CHANGED", subject: n.handle, [L10n.t("cli.memo.changedMeanwhile.error", ["now": changed(now, c), "read": changed(read, c)]),
                                                   L10n.t("cli.memo.readAgain.hint", ["command": "dsctl memo note " + CLISpell.quoted(n.handle)])])
    }

    /// `memo write <note> --file f --unchanged-since t`.
    static func write(_ c: CLICall) throws -> CLIReply {
        guard let given = c.args.values["--unchanged-since"] else {
            throw CLIProblem("USAGE", subject: "--unchanged-since", [L10n.t("cli.memo.since.error"), CLIHelp.usageLine("memo write")])
        }
        guard let since = since(given, c) else {
            throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.memo.sinceValue.error", ["value": given]), L10n.t("cli.memo.since.hint", ["example": "2026-11-27T21:08:40.123"])])
        }
        guard let lines = c.request.lines else {
            throw CLIProblem("USAGE", subject: "--file", [L10n.t("cli.memo.noFile.error"), CLIHelp.usageLine("memo write")])
        }
        let (memo, n) = try note(c, c.rest.first)
        // AC-COVER B10: the tidy job's write; a title the user gave stays theirs.
        let tidy = try CLIMemoTidy.tidiedBy(c, n)
        if abs(n.modified - since) >= 1 { throw changedMeanwhile(n, n.modified, since, c) }
        var text = String(lines.joined(separator: "\n").reversed().drop { $0 == "\n" }.reversed())
        var title = try c.args.values["--title"].map(checkedTitle)
        let tags = try c.args.values["--tags"].map(tagWords)
        var said: [String] = []
        if tidy != nil, let given = title, given != n.note.title, !n.note.defaultTitle {
            title = nil; said.append(L10n.t("cli.memo.tidy.titleKept.status", ["title": n.note.title]))
        }
        if let page = c.args.page {
            // MT-01: one page of the long route's draft; the note is written once every page is in.
            guard let tidy, let pages = tidy.job.pages else {
                throw CLIProblem("USAGE", subject: "--page", [L10n.t("cli.memo.tidy.pageOnly.error"), CLIHelp.usageLine("memo write")])
            }
            guard (1...pages.count).contains(page) else {
                throw CLIProblem("BAD_VALUE", subject: "--page \(page)", [L10n.t("cli.memo.tidy.pageRange.error", ["page": page, "pages": pages.count])])
            }
            let original = pages[page - 1]
            let lost = MemoNote.files(in: original).filter { !MemoNote.files(in: text).contains($0) }
            if !lost.isEmpty {
                throw CLIProblem("LINKS", subject: lost[0], [L10n.t("cli.memo.tidy.pageLinks.error", ["page": page, "links": lost.joined(separator: ", ")])])
            }
            if let short = MemoTidyGate.check(original: original, tidied: text) { throw CLIMemoTidy.short(short, page: page) }
            if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status")]) }
            tidy.service.memoTidyPage(n.handle, page: page, text: text, title: title)
            var written = tidy.job.written
            written[page] = text
            let missing = (1...pages.count).filter { written[$0] == nil }
            guard missing.isEmpty else {
                var lines = [L10n.t("cli.memo.tidy.pageKept.status", ["page": page, "pages": pages.count, "was": MemoTidyGate.count(original), "now": MemoTidyGate.count(text)]),
                             L10n.t("cli.memo.tidy.pagesLeft.status", ["pages": missing.map(String.init).joined(separator: ", ")])]
                lines += said
                lines.append(L10n.t("cli.page.next.hint", ["command": "dsctl memo note \(CLISpell.quoted(n.handle)) --page \(missing[0])"]))
                return CLIReply(lines: lines, data: ["note": n.handle, "page": page, "pages": pages.count, "missing": missing, "changed": changed(n.modified, c)])
            }
            text = MemoTidyGate.joined((1...pages.count).map { written[$0] ?? "" })
            if title == nil { title = tidy.job.title.flatMap { n.note.defaultTitle ? $0 : nil } }
        }
        if let tidy, let short = MemoTidyGate.check(original: tidy.job.original ?? n.note.text, tidied: text) { throw CLIMemoTidy.short(short) }
        let reply = try commit(c, memo, n, title: title, tags: tags, text: text, since: since, said: said)
        guard let tidy = tidy?.service, !c.args.check else { return reply }
        tidy.memoTidied(n.handle)
        var marked = reply
        if reply.code == "UNCHANGED" { marked = CLIReply(lines: reply.lines, data: ["note": n.handle, "file": n.name, "changed": changed(n.modified, c)]) }
        // Before the undo line of a change.
        marked.lines.insert(L10n.t("cli.memo.tidy.marked.status"), at: reply.code == "UNCHANGED" ? marked.lines.count : max(1, marked.lines.count - 1))
        marked.cue = MemoTidyCueName.tidied
        return marked
    }
    static func checkedTitle(_ title: String) throws -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard (1...80).contains(t.count), !t.contains("\n") else { throw CLIProblem("BAD_VALUE", subject: title, [L10n.t("cli.memo.title.error")]) }
        return t
    }
    /// What separates tags: a comma, as typed in English or Chinese.
    static let commas: Set<Character> = [",", "\u{FF0C}"]
    /// `工作,待办` → the tags; `none` → no tags.
    static func tagWords(_ text: String) throws -> [String] {
        if text.lowercased() == "none" { return [] }
        var seen = Set<String>()
        let tags = text.split(whereSeparator: commas.contains).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard tags.count <= 12 else { throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.memo.tagsMany.error", ["count": tags.count])]) }
        for tag in tags { try checkedTag(tag) }
        return tags
    }
    @discardableResult static func checkedTag(_ tag: String) throws -> String {
        guard (1...20).contains(tag.count), !tag.contains(where: { $0.isNewline || commas.contains($0) }) else {
            throw CLIProblem("BAD_VALUE", subject: tag, [L10n.t("cli.memo.tag.error", ["tag": tag])])
        }
        return tag
    }

    /// `memo undo <note>` (to: nil): back to what it said before the last change `dsctl` made; `memo restore <note> <n>`.
    /// What it says now is kept as a version first, so going back can be taken back too.
    static func back(_ c: CLICall, to number: Int?) throws -> CLIReply {
        let (memo, n) = try note(c, c.rest.first)
        let kept = n.note.id.map(memo.memoVersions) ?? []
        let same = { (v: CLIMemoVersion) in v.note.title == n.note.title && v.note.tags == n.note.tags && v.note.text == n.note.text }
        let version: CLIMemoVersion
        if let number {
            guard let hit = kept.first(where: { $0.number == number }) else {
                throw CLIProblem("NO_VERSION", subject: "\(number)", [L10n.t("cli.memo.noVersion.error", ["version": number, "note": n.handle]),
                                                                       L10n.t("cli.memo.versionsList.hint", ["note": CLISpell.quoted(n.handle)])])
            }
            version = hit
        } else {
            guard let hit = kept.last(where: { !same($0) }) else {
                throw CLIProblem("NO_VERSION", subject: n.handle, [L10n.t("cli.memo.nothingToUndo.error", ["note": n.handle])])
            }
            version = hit
        }
        var said = [L10n.t("cli.memo.backTo.status", ["version": version.number, "saved": when(version.saved, c)])]
        let missing = MemoNote.files(in: version.note.text).filter { !memo.memoStored([$0]).contains($0) }
        if !missing.isEmpty { said.append(L10n.t("cli.memo.versionMissing.status", ["links": missing.joined(separator: ", ")])) }
        return try commit(c, memo, n, title: version.note.title, tags: version.note.tags, text: version.note.text, said: said)
    }

    // MARK: Tags

    /// `memo tag add <tag> --note <note>`.
    static func tagAdd(_ c: CLICall) throws -> CLIReply {
        guard let tag = c.rest.first, let word = c.args.values["--note"] else { throw CLIProblem.usage("memo tag add") }
        try checkedTag(tag)
        let (memo, n) = try note(c, word)
        guard !n.note.tags.contains(tag) else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        guard n.note.tags.count < 12 else { throw CLIProblem("BAD_VALUE", subject: tag, [L10n.t("cli.memo.tagsMany.error", ["count": 13])]) }
        var said: [String] = []
        if !tagCounts(memo.memoNotes).contains(where: { $0.tag == tag }) { said.append(L10n.t("cli.memo.newTag.status", ["tag": tag])) }
        return try commit(c, memo, n, tags: n.note.tags + [tag], said: said,
                          undo: "dsctl memo tag remove \(CLISpell.quoted(tag)) --note \(CLISpell.quoted(n.handle))")
    }

    /// `memo tag remove <tag> [--note <note>]`: from one note, or from every note that has it.
    static func tagRemove(_ c: CLICall) throws -> CLIReply {
        guard let tag = c.rest.first else { throw CLIProblem.usage("memo tag remove") }
        let memo = try service(c)
        if let word = c.args.values["--note"] {
            let n = try find(word, in: memo.memoNotes)
            guard n.note.tags.contains(tag) else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
            return try commit(c, memo, n, tags: n.note.tags.filter { $0 != tag },
                              undo: "dsctl memo tag add \(CLISpell.quoted(tag)) --note \(CLISpell.quoted(n.handle))")
        }
        return try everyNote(c, memo, having: tag, line: { L10n.t("cli.memo.tagRemoved.status", ["tag": tag, "count": $0]) },
                             undo: { "dsctl memo tag add \(CLISpell.quoted(tag)) --note \(CLISpell.quoted($0))" }, undoAll: nil) { $0.filter { $0 != tag } }
    }

    /// `memo tag rename <tag> <new name>`: in every note that has it (one that has both keeps one).
    static func tagRename(_ c: CLICall) throws -> CLIReply {
        guard c.rest.count == 2 else { throw CLIProblem.usage("memo tag rename") }
        let (old, new) = (c.rest[0], try checkedTag(c.rest[1]))
        guard old != new else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let memo = try service(c)
        let merged = memo.memoNotes.filter { $0.note.tags.contains(old) && $0.note.tags.contains(new) }.count
        return try everyNote(c, memo, having: old, line: {
            L10n.t("cli.memo.tagRenamed.status", ["was": old, "now": new, "count": $0])
                + (merged > 0 ? " · " + L10n.t("cli.memo.tagMerged.status", ["count": merged, "now": new]) : "")
        }, undo: { "dsctl memo undo " + CLISpell.quoted($0) },
           undoAll: merged > 0 ? nil : "dsctl memo tag rename \(CLISpell.quoted(new)) \(CLISpell.quoted(old))") { tags in
            var seen = Set<String>()
            return tags.map { $0 == old ? new : $0 }.filter { seen.insert($0).inserted }
        }
    }

    /// One tag change in every note that has `tag`, each a write of its own (and a version of its own).
    /// `undo`: the command that takes one note's change back; `undoAll`: one that takes back all of them, when there is one.
    static func everyNote(_ c: CLICall, _ memo: CLIMemoService, having tag: String, line: (Int) -> String, undo: (String) -> String, undoAll: String?,
                          _ change: ([String]) -> [String]) throws -> CLIReply {
        let notes = memo.memoNotes.filter { $0.note.tags.contains(tag) }
        guard !notes.isEmpty else {
            throw CLIProblem("NO_TAG", subject: tag, [L10n.t("cli.memo.noTag.error", ["tag": tag]), L10n.t("cli.memo.tagsList.hint")])
        }
        let summary = line(notes.count), names = notes.prefix(8).map(\.handle).joined(separator: ", ") + (notes.count > 8 ? ", …" : "")
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + summary, "  " + names], data: ["changes": [summary]]) }
        var done: [String] = [], failed: [(String, String)] = []
        for n in notes {
            do { _ = try memo.memoWrite(n.name, title: n.note.title, tags: change(n.note.tags), text: n.note.text, unchangedSince: n.modified); done.append(n.handle) }
            catch let conflict as CLIMemoConflict { failed.append((n.handle, L10n.t("cli.memo.changedAt.status", ["now": changed(conflict.modified, c)]))) }
            catch { failed.append((n.handle, error.localizedDescription)) }
        }
        var lines = [done.isEmpty ? L10n.t("cli.memo.noneChanged.error") : L10n.t("cli.memo.changed.status"), "  " + line(done.count)]
        if !done.isEmpty { lines.append("  " + done.prefix(8).joined(separator: ", ") + (done.count > 8 ? ", …" : "")) }
        for (handle, reason) in failed { lines.append("  " + L10n.t("cli.memo.notWritten.status", ["note": handle, "reason": reason])) }
        if done.count == 1 { lines.append(L10n.t("cli.undo.hint", ["command": undo(done[0])])) }
        else if let undoAll, failed.isEmpty, !done.isEmpty { lines.append(L10n.t("cli.undo.hint", ["command": undoAll])) }
        else if !done.isEmpty { lines.append(L10n.t("cli.memo.undoEach.hint", ["command": "dsctl memo undo <note>"])) }
        return CLIReply(code: done.isEmpty ? "NOT_SAVED" : "OK", lines: lines, data: ["notes": done, "failed": failed.map(\.0)])
    }

    // MARK: Raising, removing

    /// How long `memo raise` waits for the issue before answering that it is still on its way (the call's own limit is
    /// `ToolWire.clientTimeout`).
    nonisolated(unsafe) static var raiseWait: TimeInterval = 12

    /// `memo raise <note> --to <repository>`: through the user's own `gh` / `glab` sign-in; the link goes into the note.
    static func raise(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard let word = c.args.values["--to"] else {
            throw CLIProblem("USAGE", subject: "--to", [L10n.t("cli.memo.to.error"), CLIHelp.usageLine("memo raise")])
        }
        let (memo, n) = try note(c, c.rest.first)
        let state = memo.memoState, target = try repository(word, in: state)
        if let link = n.note.issues.first(where: { $0.contains("/" + target.path + "/") }) {
            throw CLIProblem("ALREADY", subject: link, [L10n.t("cli.memo.raisedThere.error", ["link": link]), L10n.t("cli.memo.raisedThere.hint")])
        }
        guard !state.raising.contains(n.name) else {
            throw CLIProblem("BUSY", subject: n.handle, [L10n.t("cli.memo.raisingNow.error"), L10n.t("cli.memo.raisingCheck.hint", ["note": CLISpell.quoted(n.handle)])])
        }
        var answered = false
        let answer = { (reply: CLIReply) in if !answered { answered = true; done(reply) } }
        // The answer comes later, outside the call: in the replies' language all the same.
        try memo.memoRaise(n.name, to: target.id) { link, error, notice in L10n.using(CLIEngine.language) {
            if let link {
                var lines = [L10n.t("cli.memo.raisedAs.status", ["link": link])]
                if let notice { lines.append("  " + L10n.t("cli.memo.appSays.status", ["words": notice])) }
                lines.append("  " + L10n.t("cli.memo.linkInNote.status"))
                lines.append(L10n.t("cli.memo.raiseUndo.hint", ["host": target.host]))
                answer(CLIReply(lines: lines, data: ["link": link, "repository": target.path]))
            } else {
                answer(.refused(CLIProblem("NOT_RAISED", subject: target.path, [L10n.t("cli.memo.notRaisedWhy.error", ["words": error ?? "-"]),
                                                                                  L10n.t("cli.memo.signIn.hint", ["tool": target.tool, "host": target.host])]), write: true))
            }
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + raiseWait) { L10n.using(CLIEngine.language) {
            answer(CLIReply(lines: [L10n.t("cli.memo.stillRaising.status"), L10n.t("cli.memo.raisingCheck.hint", ["note": CLISpell.quoted(n.handle)])],
                            data: ["raising": true]))
        } }
    }

    /// `memo remove <note>`: the note, its recording and the files only it links go to the Trash.
    static func remove(_ c: CLICall) throws -> CLIReply {
        let (memo, n) = try note(c, c.rest.first)
        let line = L10n.t("cli.memo.removing.status", ["note": n.handle, "title": n.note.title])
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line], data: ["changes": [line]]) }
        try memo.memoRemove(n.name)
        return CLIReply(lines: [L10n.t("cli.memo.changed.status"), "  " + line, L10n.t("cli.memo.removeUndo.hint")], data: ["note": n.handle, "file": n.name])
    }

    // MARK: Repositories, folder

    /// `memo repo add <link>…`: each once `gh` / `glab` is signed in to its host.
    static func repoAdd(_ c: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let links = c.rest
        guard !links.isEmpty else { throw CLIProblem.usage("memo repo add") }
        guard links.count <= 5 else { throw CLIProblem("USAGE", subject: links[5], [L10n.t("cli.memo.repoMany.error")]) }
        let memo = try service(c)
        var lines: [String] = [], added: [String] = [], failed = 0
        func next(_ rest: ArraySlice<String>) {
            guard let link = rest.first else {
                let first = added.isEmpty ? L10n.t("cli.memo.repoNone.error") : L10n.t("cli.local.changed.status")
                var out = [first] + lines.map { "  " + $0 }
                if !added.isEmpty { out.append(L10n.t("cli.undo.hint", ["command": "dsctl memo repo remove " + CLISpell.quoted(added[0])])) }
                done(CLIReply(code: added.isEmpty ? "NOT_SAVED" : "OK", lines: out, data: ["added": added, "failed": failed]))
                return
            }
            memo.memoAddRepository(link) { result in L10n.using(CLIEngine.language) {
                switch result {
                case .success(let r):
                    let name = handles(memo.memoState.repositories).first { $0.0.id == r.id }?.1 ?? r.path
                    lines.append(L10n.t("cli.memo.repoAdded.status", ["name": name, "label": r.label, "tool": r.tool])); added.append(name)
                case .failure(let failure):
                    failed += 1
                    switch failure {
                    case .badLink: lines.append(L10n.t("cli.memo.repoBadLink.error", ["link": link]))
                    case .toolMissing(let tool): lines.append(L10n.t("cli.memo.repoNoTool.error", ["link": link, "tool": tool]))
                    case .signedOut(let tool, let host, let command):
                        lines.append(L10n.t("cli.memo.repoSignedOut.error", ["link": link, "tool": tool, "host": host]))
                        lines.append("  " + L10n.t("cli.memo.repoSignIn.hint", ["command": command]))
                    }
                }
                next(rest.dropFirst())
            } }
        }
        next(links[...])
    }

    /// `memo repo remove <repository>`.
    static func repoRemove(_ c: CLICall) throws -> CLIReply {
        guard let word = c.rest.first else { throw CLIProblem.usage("memo repo remove") }
        let memo = try service(c), target = try repository(word, in: memo.memoState)
        if target.builtIn {
            throw CLIProblem("BUILT_IN", subject: word, [L10n.t("cli.memo.builtInStays.error"), L10n.t("cli.memo.builtInHide.hint", ["command": "dsctl set memo-feedback off"])])
        }
        let line = L10n.t("cli.memo.repoRemoved.status", ["label": target.label])
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line], data: ["changes": [line]]) }
        memo.memoRemoveRepository(target.id)
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + line,
                                L10n.t("cli.undo.hint", ["command": "dsctl memo repo add " + CLISpell.quoted("https://" + target.host + "/" + target.path)])],
                        data: ["removed": target.path])
    }

    /// `memo folder <path>`: where new notes go and which notes the App shows. The notes in the old folder stay there.
    static func folder(_ c: CLICall) throws -> CLIReply {
        guard let given = c.rest.first else { throw CLIProblem.usage("memo folder") }
        let path = Paths.standardized(Paths.expandingTilde(given))   // XP-103: the Foundation calls on macOS
        var directory: ObjCBool = false
        guard Paths.isAbsolute(path), path.utf8.count <= 1024 else {
            throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.memo.folderPath.error", ["path": given])])
        }
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
            throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.memo.folderMissing.error", ["path": given]), L10n.t("cli.memo.folderMake.hint")])
        }
        let memo = try service(c), old = memo.memoState.folder
        guard path != Paths.standardized(old) else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let there = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.count
        let lines = [L10n.t("cli.memo.folderChange.status", ["was": shortened(old), "now": shortened(path), "count": there]),
                     L10n.t("cli.memo.folderStays.status", ["count": memo.memoNotes.count])]
        if c.args.check { return CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status")] + lines.map { "  " + $0 }, data: ["changes": lines]) }
        memo.memoSetFolder(path)
        return CLIReply(lines: [L10n.t("cli.local.changed.status")] + lines.map { "  " + $0 }
                        + [L10n.t("cli.undo.hint", ["command": "dsctl memo folder " + CLISpell.quoted(shortened(old))])],
                        data: ["folder": path, "was": old, "notes": there])
    }
}

/// One note as the App reads it from the folder.
package struct CLIMemoNote {
    /// The file name, `2026-11-27 2105 周会.md`.
    package var name: String
    package var note: MemoNote
    /// When the file last changed, in ms since 1970 (what `--unchanged-since` is checked against).
    package var modified: Double
    package init(name: String, note: MemoNote, modified: Double) { self.name = name; self.note = note; self.modified = modified }
    /// What commands call it: its id, or its file name when it has none.
    package var handle: String { note.id.flatMap { MemoNote.validID($0) ? $0 : nil } ?? name }
}

/// What a note said before one change `dsctl` made.
package struct CLIMemoVersion {
    package var number: Int
    package var saved: Date
    package var note: MemoNote
    package init(number: Int, saved: Date, note: MemoNote) { self.number = number; self.saved = saved; self.note = note }
}

package struct CLIMemoRepository: Equatable {
    package var id: String
    /// `github`, `gitlab`.
    package var kind: String
    package var host: String
    package var path: String
    /// The built-in feedback repository.
    package var builtIn = false
    package init(id: String, kind: String, host: String, path: String, builtIn: Bool = false) {
        self.id = id; self.kind = kind; self.host = host; self.path = path; self.builtIn = builtIn
    }
    package var tool: String { kind == "github" ? "gh" : "glab" }
    package var label: String { (kind == "github" ? "GitHub · " + path : "GitLab · " + host + "/" + path) }   // l10n: data (service names)
}

package struct CLIMemoState {
    package var folder: String
    package var repositories: [CLIMemoRepository]
    /// The built-in feedback repository is shown (`set memo-feedback`).
    package var feedback: Bool
    /// Notes being raised now, by file name.
    package var raising: [String]
    package init(folder: String, repositories: [CLIMemoRepository], feedback: Bool = true, raising: [String] = []) {
        self.folder = folder; self.repositories = repositories; self.feedback = feedback; self.raising = raising
    }
}

/// A write found the note changed after the time it was read (`modified`: its time of change now, ms).
package struct CLIMemoConflict: Error { package var modified: Double; package init(modified: Double) { self.modified = modified } }

/// A note written: as it is now, and the number of the version that keeps what it said before (nil when none was kept).
package struct CLIMemoWritten {
    package var note: CLIMemoNote
    package var version: Int?
    package init(note: CLIMemoNote, version: Int?) { self.note = note; self.version = version }
}

/// Why a repository was not added.
package enum CLIMemoRepositoryFailure: Error, Equatable {
    case badLink
    case toolMissing(String)
    /// The tool, the host, and the command that signs in.
    case signedOut(String, String, String)
}

/// The App's notes (`MemoSession.shared`); `dsctl` alone has none (`NEEDS_APP`).
package protocol CLIMemoService {
    var memoState: CLIMemoState { get }
    /// Every note in the folder, newest first.
    var memoNotes: [CLIMemoNote] { get }
    /// Which of these stored files (`图片/…`, `附件/…`) are in the folder.
    func memoStored(_ paths: [String]) -> Set<String>
    /// Keeps what the note says now as a version, then writes it (a new title renames the file). Throws
    /// `CLIMemoConflict` when it changed after `unchangedSince`.
    func memoWrite(_ name: String, title: String, tags: [String], text: String, unchangedSince: Double) throws -> CLIMemoWritten
    /// Oldest first.
    func memoVersions(_ id: String) -> [CLIMemoVersion]
    func memoRemove(_ name: String) throws
    /// Raises the note; `done` once, with the link, or why not; and what the App left out (images it could not send).
    func memoRaise(_ name: String, to repository: String, done: @escaping (_ link: String?, _ error: String?, _ notice: String?) -> Void) throws
    func memoAddRepository(_ link: String, done: @escaping (Result<CLIMemoRepository, CLIMemoRepositoryFailure>) -> Void)
    func memoRemoveRepository(_ id: String)
    func memoSetFolder(_ path: String)
}
