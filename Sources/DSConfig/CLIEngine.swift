import Foundation

/// AC-TEXT (redesign.md §三): one engine for `dsctl`. The App runs it on every request; `dsctl` runs the same code
/// alone when the App is not running, and can then only read. A request is the command line's own words; the reply
/// is text for a person, with the same facts as data for `--json`.

/// Where the engine runs: the App (it can write) or `dsctl` alone (read-only).
package protocol CLIHost: AnyObject {
    var current: Configuration { get }
    var history: ConfigHistory? { get }
    /// The folder `calls.jsonl` is in (the history's), for `usage` and for who made each change.
    var callFolder: URL? { get }
    /// What `dsctl` alone says: the App, the controller, the front app.
    var runtime: CLIRuntime { get }
    /// Whether this host can write (the App).
    var canWrite: Bool { get }
    /// Writes a commit through AC-CORE (actor `agent`); only called when `canWrite`.
    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void)
    /// Where the Agent Skill is installed (`ToolSkill.status`).
    func skillStatus() -> [String: Any]
    /// The file `current` should have come from and why it was not read (it does not pass the checks), so `current`
    /// is the built-in one. Only `dsctl` without the App has this: the App keeps the last file that passed.
    var notRead: (file: String, error: String)? { get }
}

package extension CLIHost {
    var notRead: (file: String, error: String)? { nil }
}

/// What the App is doing now.
package struct CLIRuntime {
    package var running: Bool
    /// `bluetooth`, `usb`, nil when no controller is connected.
    package var controller: String?
    package var handedBack = false
    /// `dsctl` alone, where nothing says that the App is not running: this process is kept from it (an Agent's sandbox),
    /// or the App itself started the Agent (`CLIAgent.startedByApp`).
    package var unreachable = false
    package var frontApp: String?
    /// The language DS Control's own window shows (`zh-Hans`): names the user sees are written in it.
    package var uiLanguage: String
    package var appVersion: String
    package var historyError: String?
    /// Why the last edit of `config.json` made outside DS Control was not loaded; nil when it was, or there was none.
    package var outsideEdit: String?
    package init(running: Bool, controller: String? = nil, handedBack: Bool = false, frontApp: String? = nil, uiLanguage: String,
                 appVersion: String, historyError: String? = nil, outsideEdit: String? = nil) {
        self.running = running; self.controller = controller; self.handedBack = handedBack; self.frontApp = frontApp
        self.uiLanguage = uiLanguage; self.appVersion = appVersion; self.historyError = historyError; self.outsideEdit = outsideEdit
    }
}

/// A call: the words after `dsctl`, and what `dsctl` adds.
package struct CLIRequest {
    package var words: [String]
    /// Which Agent made the call (`Claude Code`), from its environment; nil for a person.
    package var agent: String?
    /// `apply <file>`: the file's lines, read by `dsctl` where it runs.
    package var lines: [String]?
    /// AC-COVER B5: the name in the App's inbox (`ToolInbox`) of the file the call hands over (`voice import <file>`),
    /// copied there by `dsctl`.
    package var inbox: String?
    package init(words: [String], agent: String? = nil, lines: [String]? = nil) { self.words = words; self.agent = agent; self.lines = lines }
    package var json: Bool { words.contains("--json") }
}

/// The words of one command once the options are taken out.
package struct CLIArgs {
    package var command: String
    package var words: [String] = []
    package var app: String?
    package var name: String?
    package var page: Int?
    package var days: Int?
    package var flags: Set<String> = []
    /// Every option given with a value, as written (`--gain` → `0.8`).
    package var values: [String: String] = [:]
    package var given: [String] = []
    package var check: Bool { flags.contains("--check") }
    package var replace: Bool { flags.contains("--replace") }
    package var all: Bool { flags.contains("--all") }

    /// What an option takes: nothing, one word, every word up to the next option, or a count (1 to 10000).
    package enum Kind { case flag, word, words, count }
    /// Every option, once (AC-COVER B0: a command lists the ones it takes, `CLICommand.options`). The order is the one
    /// a misspelling is matched in.
    package static let options: [(name: String, kind: Kind)] = [
        ("--app", .word), ("--name", .words), ("--page", .count), ("--days", .word), ("--feel", .word), ("--gain", .word),
        ("--like", .word), ("--file", .word), ("--layer", .count), ("--for", .word),
        ("--voice", .word), ("--cue", .word), ("--light", .word), ("--volume", .word), ("--priority", .word),
        ("--only-if-used", .word), ("--from", .word), ("--to", .word), ("--symbol", .word), ("--place", .word), ("--title", .words),
        ("--tag", .word), ("--tags", .word), ("--note", .word), ("--unchanged-since", .word), ("--drop", .words),
        ("--kind", .word), ("--why", .word), ("--step-delay", .word), ("--in", .word),
        ("--replace", .flag), ("--check", .flag), ("--all", .flag), ("--json", .flag), ("--tidied", .flag), ("--refresh", .flag), ("--no-refresh", .flag),
        ("--help", .flag),
    ]
    static var valued: [String] { options.filter { $0.kind != .flag }.map(\.name) }
    static var switches: [String] { options.filter { $0.kind == .flag }.map(\.name) }
    static func kind(_ name: String) -> Kind? { options.first { $0.name == name }?.kind }

    /// `--app` takes one word (quote a name with spaces); `--name` takes every word up to the next option, so
    /// `--name PR 列表` works last on the line.
    package static func parse(_ all: [String]) throws -> CLIArgs {
        var out = CLIArgs(command: "")
        var positional: [String] = [], i = 0
        while i < all.count {
            var word = all[i], inline: String? = nil
            if word.hasPrefix("--"), let eq = word.firstIndex(of: "=") {
                inline = String(word[word.index(after: eq)...]); word = String(word[..<eq])
            }
            if word == "--" { positional += all[(i + 1)...]; break }
            if word == "-h" { out.flags.insert("--help"); out.given.append("--help"); i += 1; continue }
            guard word.hasPrefix("--"), word.count > 2 else { positional.append(word); i += 1; continue }
            guard let kind = kind(word) else {
                let near = CLISpell.nearest(word, in: valued + switches)
                throw CLIProblem("USAGE", subject: word, [L10n.t("cli.option.none.error", ["option": word])]
                                 + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.help.more.hint")])
            }
            if kind == .flag { out.flags.insert(word); out.given.append(word); i += 1; continue }
            var value: [String] = inline.map { [$0] } ?? []
            i += 1
            if inline == nil {
                if kind == .words {
                    while i < all.count, !all[i].hasPrefix("--") { value.append(all[i]); i += 1 }
                } else if i < all.count, !all[i].hasPrefix("--") { value.append(all[i]); i += 1 }
            }
            guard !value.isEmpty else { throw CLIProblem("USAGE", subject: word, [L10n.t("cli.option.value.error", ["option": word])]) }
            out.given.append(word)
            let text = value.joined(separator: " ")
            out.values[word] = text
            switch word {
            case "--app": out.app = text
            case "--name": out.name = text
            // `usage --days 7` counts days; `alarm add … --days weekdays` names them (AC-COVER B5).
            case "--days": out.days = Int(text).flatMap { (1...10_000).contains($0) ? $0 : nil }
            default:
                guard kind == .count else { break }
                guard let n = Int(text), n >= 1, n <= 10_000 else {
                    throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.option.number.error", ["option": word, "value": text])])
                }
                if word == "--page" { out.page = n }
            }
        }
        out.command = positional.first ?? ""
        out.words = Array(positional.dropFirst())
        return out
    }
}

/// A configuration being changed by one command (or every line of `apply`): each change is checked by the validator
/// on the spot, so a refused line names its own reason.
package struct CLIDraft {
    package let start: Configuration
    package private(set) var configuration: Configuration
    /// Lines a write adds below its change lines (`Only in Google Chrome; other apps still type /.`).
    package var notes: [String] = []
    package init(_ configuration: Configuration) { start = configuration; self.configuration = configuration }

    /// AC-COVER B3: the feels that went with their function in this write (`Configuration.feelsCleared`).
    package private(set) var feelsCleared: [Configuration.FeelCleared] = []
    /// The triggers' resting effects that went with the last function there (`Configuration.restsCleared`).
    package private(set) var restsCleared: [Configuration.RestCleared] = []
    /// What the write says below its change lines: the notes, then the feels and resting effects that went with their function (one
    /// chosen again before the write ends is not said).
    package var said: [String] { notes + CLIFeels.notes(feelsCleared, in: configuration) + CLIFeels.notes(restsCleared, in: configuration) }

    /// AC-COVER B3: after each change, a feel whose function changed goes with it, and the reply says so.
    /// `follow: false` only for `undo`, which puts back what a change took, feels included.
    package mutating func change(follow: Bool = true, _ edit: (inout ConfigDocument) throws -> Void) throws {
        var document = ConfigDocument(configuration)
        try edit(&document)
        var next: Configuration
        do { next = try Configuration.validated(document.data) } catch { throw CLIProblem.invalid(error) }
        if follow {
            let followed: (next: Configuration, feels: [Configuration.FeelCleared], rests: [Configuration.RestCleared])
            // A document has no trash: without this every combo in it would look deleted for good.
            next.trash = configuration.trash; next.editedAt = configuration.editedAt
            do { followed = try Configuration.following(from: configuration, to: next) } catch { throw CLIProblem.invalid(error) }
            next = followed.next; feelsCleared += followed.feels; restsCleared += followed.rests
        }
        configuration = next
    }
}

package final class CLIEngine {
    package let host: CLIHost
    /// The blocks only a person changes (`ToolHumanOnly`); the App passes its own.
    package var humanOnly: Set<String> = ToolHumanOnly.blocks
    /// What `dsctl usage` and `history` read calls from; tests set it.
    package var now: () -> Date = Date.init
    /// The calendar `alarm` counts days and times in (AC-COVER B5); tests set one.
    package var calendar = Calendar.current

    package init(host: CLIHost) { self.host = host }

    /// The language every reply is in: English, whatever DS Control's window shows (redesign §二 7).
    package static let language = "en"

    /// Whether the words ask for a change (`bind …`, `macro add …`), so a refusal starts `Not changed:` and the App
    /// plays the commit or refused cue.
    package static func isWrite(_ words: [String]) -> Bool {
        if let args = try? CLIArgs.parse(words) {
            if args.flags.contains("--help") { return false }
            return CLICommands.find(args.command, args.words)?.writes ?? false
        }
        return CLICommands.find(words)?.writes ?? false
    }

    /// Runs one call. `done` is called once, on the caller's thread for a read, after the commit for a write.
    package func run(_ request: CLIRequest, onProgress: ((String) -> Void)? = nil, done: @escaping (CLIReply) -> Void) {
        let ui = host.runtime.uiLanguage
        L10n.using(Self.language) {
            do {
                let args = try CLIArgs.parse(request.words)
                try dispatch(args, request: request, ui: ui, onProgress: onProgress, done: done)
            } catch let problem as CLIProblem {
                done(CLIReply.refused(problem, write: Self.isWrite(request.words)))
            } catch {
                done(CLIReply.refused(CLIProblem.invalid(error), write: false))
            }
        }
    }

    // MARK: Dispatch

    func dispatch(_ args: CLIArgs, request: CLIRequest, ui: String, onProgress: ((String) -> Void)? = nil, done: @escaping (CLIReply) -> Void) throws {
        // AC-COVER B10: the App's tidy job reads and writes its own note, nothing else.
        if let agent = request.agent { try CLIMemoTidy.gate(args, agent: agent, host: host) }
        // Per-module / per-command `--help` / `-h` returns focused usage + module guide without executing or triggering
        // human-only / offline / file-read errors.
        if args.flags.contains("--help") {
            done(try CLIHelp.flagHelp(command: args.command, words: args.words, ui: ui))
            return
        }
        // What only the user changes is said first, whatever command the words would be (coverage.md §四).
        if let row = CLIHumanOnly.row(forCommand: args.command, args.words) {
            throw CLIHumanOnly.refusal(row.name, ui: ui, tried: ([args.command] + args.words).joined(separator: " "))
        }
        guard let command = CLICommands.find(args.command, args.words) else { throw CLIHelp.noCommand(args.command) }
        // A file that does not pass the checks: describing the built-in configuration instead would tell the Agent
        // what the user has not set (seen 2026-11-29, supplement §四 2).
        if let (file, error) = host.notRead, command.readsFile {
            let reason = L10n.t("cli.notRead.file.error", ["file": file, "error": error])
            var lines = [command.writes ? reason : L10n.t("cli.notRead.status", ["reason": reason]), L10n.t("cli.notRead.hint")]
            let shown = L10n.using(ui) { L10n.t("diagnostics.title") }
            if shown != L10n.t("cli.notRead.page.label") { lines.append("  " + L10n.t("cli.notRead.shown.hint", ["page": shown])) }
            throw CLIProblem("NOT_READ", subject: file, lines)
        }
        try allow(command.options, args: args, as: command.name)
        let call = CLICall(engine: self, command: command, args: args, request: request, ui: ui, current: host.current, onProgress: onProgress)
        if let most = command.most { try call.most(most) }
        if let read = command.read { done(try read(call)) }
        else if let edit = command.edit {
            var draft = CLIDraft(call.current)
            try edit(call, &draft)
            try finish(draft, check: args.check, done: done)
        } else if let act = command.act { try act(call, done) }
    }

    /// Options the command does not take are refused with its usage.
    func allow(_ options: Set<String>, args: CLIArgs, as name: String) throws {
        if let extra = args.given.first(where: { $0 != "--json" && !options.contains($0) }) {
            var lines = [L10n.t("cli.option.notHere.error", ["command": name.isEmpty ? "dsctl" : name, "option": extra])]
            // `apply f --app X`: the file's lines each carry their own options.
            if name == "apply" { lines.append(L10n.t("cli.apply.perLine.hint", ["option": extra])) }
            throw CLIProblem("USAGE", subject: extra, lines + [CLIHelp.usageLine(name)])
        }
    }

    /// `dsctl`, `help` (they answer when the file was not read too: `help` always).
    static let commands: [CLICommand] = [
        .read("", "dsctl", most: 0) { c in c.engine.status(ui: c.ui) },
        .read("help", "dsctl help [command|module]", readsFile: false, listed: false) { c in
            CLIHelp.help(c.rest.isEmpty ? nil : c.rest.joined(separator: " "), ui: c.ui)
        },
    ]
    /// What is about the tool itself, and `apply`.
    static let tools: [CLICommand] = [
        .read("human-only", "dsctl human-only [name]", most: 1, readsFile: false) { c in try CLIHumanOnly.list(c.rest.first, ui: c.ui) },
        .read("skill", "dsctl skill", readsFile: false) { c in
            if let word = c.rest.first, word != "status" {
                // Installing or turning the Skill on or off is the user's; any other word is no form of `skill`.
                guard CLIHumanOnly.skillVerbs.contains(word) else { throw CLIProblem.usage("skill") }
                throw CLIHumanOnly.refusal("agent-skill", ui: c.ui, tried: "skill " + word)
            }
            return CLIHumanOnly.skill(c.host.skillStatus())
        },
        .act("apply", "dsctl apply <file> [--check]", options: ["--check"]) { c, done in try c.engine.apply(c, done: done) },
    ]

    // MARK: Writing

    func finish(_ draft: CLIDraft, check: Bool, done: @escaping (CLIReply) -> Void) throws {
        let current = draft.start, candidate = draft.configuration
        guard candidate.version != current.version else {
            done(CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")] + draft.said, version: current.version)); return
        }
        let diff = ConfigTransaction.diff(current.fileObject, candidate.fileObject)
        do { try ToolHumanOnly.check(diff, blocks: humanOnly) } catch {
            let block = diff.lazy.flatMap { ToolHumanOnly.blocksTouched(by: $0.path) }.first(where: humanOnly.contains) ?? "agent"
            throw CLIHumanOnly.refusal(CLIHumanOnly.row(forBlock: block)?.name ?? "agent-permissions", ui: host.runtime.uiLanguage, tried: nil)
        }
        let changes = CLIChanges.lines(from: current, to: candidate), said = draft.said + CLIProfile.notes(diff, in: candidate)
        if check {
            done(CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status")] + changes.map { "  " + $0 } + said.map { "  " + $0 },
                          data: ["changes": changes], version: current.version))
            return
        }
        guard host.canWrite else {
            throw host.runtime.unreachable ? CLIProblem("UNREACHABLE", [L10n.t("cli.unreachable.error"), L10n.t("cli.unreachable.hint")])
                : CLIProblem("OFFLINE", [L10n.t("cli.offline.error"), L10n.t("cli.offline.hint")])
        }
        let request = ConfigCommitRequest(base: current.version, ops: ConfigTransaction.changeOps(from: current, to: candidate), actor: .agent)
        host.commit(request) { [host] result in
            L10n.using(Self.language) {
                if let first = result.problems.first, first.rule == "transaction.write", ["busy", "releasePending", "unavailable"].contains(first.reason) {
                    done(.refused(CLIProblem("BUSY", [L10n.t("cli.busy.error"), L10n.t("cli.busy.hint")]), write: true)); return
                }
                guard result.ok else {
                    if result.problems.contains(where: { $0.code == .stale }) {
                        done(.refused(CLIProblem("BUSY", [L10n.t("cli.stale.error"), L10n.t("cli.busy.hint")]), write: true)); return
                    }
                    let reasons = result.problems.map(\.reason).filter { !$0.isEmpty }
                    done(.refused(CLIProblem("INVALID", reasons.isEmpty ? [L10n.t("cli.invalid.error")] : Array(reasons.prefix(3))), write: true)); return
                }
                let versions = ToolVersions(history: host.history, current: result.version)
                let name = versions.display(versions.name(result.version) ?? result.version, now: self.now())
                var lines = [L10n.t("cli.changed.status", ["version": name])] + changes.map { "  " + $0 } + said.map { "  " + $0 }
                lines.append(L10n.t("cli.undo.hint", ["command": "dsctl undo " + CLISpell.quoted(name)]))
                done(CLIReply(lines: lines, data: ["version": name, "changes": changes], version: result.version))
            }
        }
    }

    /// `apply <file>`: each line a write command of the configuration (`bind …`, `unbind …`, `set …`, `macro add …`),
    /// all on one draft; a line with a problem means nothing is written, and every such line says why.
    func apply(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard let given = call.request.lines else {
            throw CLIProblem("USAGE", subject: "apply", [L10n.t("cli.apply.noFile.error"), CLIHelp.usageLine("apply")])
        }
        var draft = CLIDraft(host.current), problems: [(Int, String, CLIProblem)] = [], count = 0
        for (index, raw) in given.enumerated() {
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            count += 1
            do {
                var words = try CLIWords.split(text)
                if words.first == "dsctl" { words.removeFirst() }
                let line = try CLIArgs.parse(words)
                if line.flags.contains("--check") || line.flags.contains("--json") {
                    throw CLIProblem("USAGE", subject: "apply", [L10n.t("cli.apply.lineOption.error")])
                }
                if let row = CLIHumanOnly.row(forCommand: line.command, line.words) { throw CLIHumanOnly.refusal(row.name, ui: call.ui, tried: text) }
                guard let command = CLICommands.find(line.command, line.words), let edit = command.edit else {
                    throw CLIProblem("USAGE", subject: line.command, [L10n.t("cli.apply.notWrite.error", ["command": line.command])])
                }
                try allow(command.options, args: line, as: command.name)
                var step = CLICall(engine: self, command: command, args: line, request: call.request, ui: call.ui, current: draft.configuration)
                step.inApply = true
                if let most = command.most { try step.most(most) }
                var next = draft
                try edit(step, &next)
                draft = next
            } catch let problem as CLIProblem where problem.code == "UNCHANGED" {
                continue
            } catch {
                problems.append((index + 1, text, CLIProblem.invalid(error)))
            }
        }
        guard count > 0 else { throw CLIProblem("USAGE", subject: "apply", [L10n.t("cli.apply.empty.error")]) }
        if !problems.isEmpty {
            var lines = [L10n.t("cli.apply.problems.error", ["bad": problems.count, "count": count])]
            let rows = problems.map { ["line \($0.0)", $0.1, ($0.2.lines.first ?? $0.2.code) + ($0.2.lines.count > 1 ? " · " + $0.2.lines[1] : "")] }
            lines += CLIText.columns(rows, indent: "  ")
            throw CLIProblem("LINES", subject: problems.first.map { "line \($0.0)" }, lines)
        }
        try finish(draft, check: call.args.check, done: done)
    }

    // MARK: Status

    func status(ui: String) -> CLIReply {
        let runtime = host.runtime, current = host.current
        var first: [String] = []
        if runtime.running {
            first.append(L10n.t("cli.status.running.status"))
            first.append(L10n.t("cli.status.controller.status", ["link": runtime.controller.map { L10n.of("cli.status.link", $0 + ".name", fallback: $0) } ?? L10n.t("cli.status.noController.status")]))
            if runtime.handedBack { first.append(L10n.t("cli.status.handedBack.status")) }
            if let id = runtime.frontApp {
                let name = CLISpell.appName(id)
                first.append(L10n.t(current.apps[id] == nil ? "cli.status.frontGlobal.status" : current.profileOff(id) ? "cli.status.frontOff.status" : "cli.status.frontOwn.status", ["app": name]))
            }
        } else {
            first.append(L10n.t(runtime.unreachable ? "cli.status.unreachable.status" : "cli.status.offline.status"))
        }
        let language = Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: ui.split(separator: "-").first.map(String.init) ?? ui) ?? ui
        var lines = [first.joined(separator: " · "), L10n.t("cli.status.language.status", ["language": language])]
        let versions = ToolVersions(history: host.history, current: current.version)
        let verName = versions.display(versions.currentName, now: now())
        let warnings = WarningRules.current(current).map(\.reason).filter { !$0.isEmpty }
        var config = L10n.t("cli.status.version.status", ["version": verName])
        if !warnings.isEmpty { config += " · " + L10n.t("cli.status.warnings.status", ["count": warnings.count, "first": warnings[0]]) }
        lines.append(config)
        if let reason = runtime.outsideEdit { lines.append(L10n.t("cli.status.outsideEdit.status", ["reason": reason])) }
        if let error = runtime.historyError { lines.append(L10n.t("cli.status.historyError.status", ["error": error])) }
        // AC-COVER B1 (supplement §四 1): the Skill an Agent reads came with another DS Control, so what it says may
        // not be what this dsctl does. Refreshing it is the user's (`agent-skill`).
        let skillStale = host.skillStatus()["stale"] as? Bool ?? false
        if skillStale {
            lines.append(L10n.t("cli.status.skillStale.status"))
            lines.append(L10n.t("cli.status.skillStale.hint", ["where": L10n.t("cli.humanOnly.agent-skill.where.hint")]))
        }
        // AC-COVER B10: notes the App will tidy once it gets to them.
        let tidying = (host as? CLIMemoTidyService)?.memoTidyState.entries.filter { $0.state == "waiting" || $0.state == "running" }.count ?? 0
        if tidying > 0 { lines.append(L10n.t("cli.status.tidying.status", ["count": tidying, "command": "dsctl memo tidy"])) }
        if !runtime.running { lines.append(L10n.t(runtime.unreachable ? "cli.unreachable.hint" : "cli.offline.hint")) }
        lines.append(L10n.t("cli.status.next.hint"))
        var data: [String: Any] = ["running": runtime.running, "uiLanguage": ui, "version": verName, "warnings": warnings,
                                   "appVersion": runtime.appVersion]
        if runtime.unreachable { data["unreachable"] = true }
        if let c = runtime.controller { data["controller"] = c }
        if let f = runtime.frontApp { data["frontApp"] = ["id": f, "name": CLISpell.appName(f), "ownSettings": current.apps[f] != nil, "profileOff": current.profileOff(f)] }
        if let reason = runtime.outsideEdit { data["outsideEdit"] = reason }
        if skillStale { data["skillStale"] = true }
        return CLIReply(lines: lines, data: data, version: current.version)
    }
}

/// `apply` lines: split like a shell (quotes, backslashes), without running anything.
package enum CLIWords {
    /// The lines of a file or of standard input; Windows' programs end a line with two characters, which Swift takes for one.
    package static func lines(_ text: String) -> [String] {
        // A file or a pipe of Windows' programs may begin with a byte order mark.
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines
    }
    package static func split(_ line: String) throws -> [String] {
        var words: [String] = [], word = "", quote: Character? = nil, inWord = false, escape = false
        for ch in line {
            // A backslash before anything that needs none is one: `C:\Users\me`.
            if escape, !(quote == nil ? " \t\"'\\$`!*?[](){}#&;|<>~" : "\"\\$`").contains(ch) { word.append("\\") }
            if escape { word.append(ch); escape = false; inWord = true; continue }
            if ch == "\\", quote != "'" { escape = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { word.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; inWord = true; continue }
            if ch == " " || ch == "\t" {
                if inWord { words.append(word); word = ""; inWord = false }
                continue
            }
            word.append(ch); inWord = true
        }
        if quote != nil || escape { throw CLIProblem("USAGE", subject: "apply", [L10n.t("cli.apply.quote.error")]) }
        if inWord { words.append(word) }
        return words
    }
}
