import Foundation

/// AC-COVER B0: every `dsctl` command in one table. The engine finds a call's command here, checks its options, the
/// file and what only the user changes in one place, then runs it; `help`, `apply`, the App's cues and the call log
/// read the same rows, so a new command cannot slip past any of them. Each area keeps its commands next to its code
/// (`CLIKeys.commands`) and adds one line to `groups`.
package struct CLICommand {
    /// `bind`, `macro add`, `""` for `dsctl` alone.
    package let name: String
    package let usage: String
    /// The options it takes besides `--json`.
    package var options: Set<String> = []
    /// Whether it answers from the configuration file, so a file that does not pass the checks stops it (`NOT_READ`).
    package var readsFile = true
    /// Shown by `help`.
    package var listed = true
    /// The most words after its name; nil when any number (the command says what is wrong).
    package var most: Int?
    /// AC-COVER B5: its last word is a file `dsctl` copies into the App's inbox (`ToolInbox`, `CLIRequest.inbox`).
    package var handsFile = false
    /// Whether an `act` command writes persistent state (so refusals start `Not changed:` and play `ToolCue`).
    package var changesConfig = true
    /// Whether a non-config `act` command interacts with live UI (`dsctl pick …`), shown under Interact in `help`.
    package var screenAct = false
    /// A read: answers at once.
    package var read: ((CLICall) throws -> CLIReply)?
    /// A write of the configuration: changes a draft, which the engine then checks (`--check`) or commits. `apply`
    /// runs the same for each of its lines.
    package var edit: ((CLICall, inout CLIDraft) throws -> Void)?
    /// A command that is not a draft of the configuration (a note, a voice file, `apply`, or live UI `pick`): it
    /// answers through `done` once.
    package var act: ((CLICall, @escaping (CLIReply) -> Void) throws -> Void)?

    package enum Kind: String { case read, act, write }
    package var writes: Bool { edit != nil || (act != nil && changesConfig) }
    package var kind: Kind { read != nil ? .read : (writes ? .write : (screenAct ? .act : .read)) }
    /// What it does, from the dictionary (`cli.help.<name>.hint`).
    package var hint: String { L10n.of("cli.help", (name.isEmpty ? "status" : name.replacingOccurrences(of: " ", with: "-")) + ".hint") }
    /// The words of its name (`["macro", "add"]`).
    package var path: [String] { name.isEmpty ? [""] : name.split(separator: " ").map(String.init) }

    package static func read(_ name: String, _ usage: String, options: Set<String> = [], most: Int? = nil, readsFile: Bool = true,
                             listed: Bool = true, _ run: @escaping (CLICall) throws -> CLIReply) -> CLICommand {
        CLICommand(name: name, usage: usage, options: options, readsFile: readsFile, listed: listed, most: most, read: run)
    }
    package static func edit(_ name: String, _ usage: String, options: Set<String> = [], most: Int? = nil,
                             _ run: @escaping (CLICall, inout CLIDraft) throws -> Void) -> CLICommand {
        CLICommand(name: name, usage: usage, options: options.union(["--check"]), most: most, edit: run)
    }
    package static func act(_ name: String, _ usage: String, options: Set<String> = [], most: Int? = nil, readsFile: Bool = true,
                            handsFile: Bool = false, changesConfig: Bool = true, screenAct: Bool = false,
                            _ run: @escaping (CLICall, @escaping (CLIReply) -> Void) throws -> Void) -> CLICommand {
        CLICommand(name: name, usage: usage, options: options, readsFile: readsFile, most: most, handsFile: handsFile,
                   changesConfig: changesConfig, screenAct: screenAct, act: run)
    }
}

/// One call of a command: its words, the configuration it reads (the file's, or the draft so far in `apply`) and the
/// engine's host.
package struct CLICall {
    package let engine: CLIEngine
    package let command: CLICommand
    package let args: CLIArgs
    package let request: CLIRequest
    /// The language DS Control's window shows.
    package let ui: String
    package let current: Configuration
    /// One line of `apply`: what the whole file would touch is checked once, at the end.
    package var inApply = false
    /// Optional streaming progress callback for commands waiting on controller interaction (`dsctl pick …`).
    package var onProgress: ((String) -> Void)? = nil
    package var host: CLIHost { engine.host }
    package var now: Date { engine.now() }
    package var calendar: Calendar { engine.calendar }
    /// The words after the command's name (`macro add x` → `["x"]`).
    package var rest: [String] { Array(args.words.dropFirst(command.path.count - 1)) }
    package var text: String { rest.joined(separator: " ") }
    package func app() throws -> CLISpell.App { try CLISpell.app(args.app, in: current) }
    package func most(_ count: Int) throws { if rest.count > count { throw CLIProblem.usage(command.name) } }
    /// What only the App can do (play a feel, read a note): the host's, or `NEEDS_APP` when `dsctl` runs alone.
    package func service<T>(_ type: T.Type, for what: String) throws -> T {
        if let service = host as? T { return service }
        if host.runtime.unreachable { throw CLIProblem("UNREACHABLE", subject: command.name, [L10n.t("cli.unreachable.error"), L10n.t("cli.unreachable.hint")]) }
        throw CLIProblem("NEEDS_APP", subject: command.name, [L10n.t("cli.needsApp.error", ["what": what]), L10n.t("cli.needsApp.hint")])
    }
}

package enum CLICommands {
    /// Every command, in the order `help` lists them (reads, then writes, each in this order).
    package static let groups: [[CLICommand]] = [
        CLIEngine.commands,
        CLIDocs.commands,
        CLIKeys.commands,
        CLIFeels.commands,
        CLICues.commands,
        CLIEvents.commands,
        CLITriggerEffects.commands,
        CLIAlarms.commands,
        CLIVoices.commands,
        CLILight.commands,
        CLITheme.commands,
        CLIFilter.commands,
        CLIWheels.commands,
        CLIHandoff.commands,
        CLIThisMac.commands,
        CLIPick.commands,
        CLIGo.commands,
        CLIPadKeyboard.commands,
        CLIHandBack.commands,
        CLIProfile.commands,
        CLIMemo.commands,
        CLIMemoTidy.commands,
        CLILists.commands,
        CLIMacros.commands,
        CLISettings.commands,
        CLIHistory.commands,
        CLIEngine.tools,
    ]
    package static let all: [CLICommand] = groups.flatMap { $0 }

    /// The command the words name: the longest name they start with (`macro add` before `macro`).
    package static func find(_ command: String, _ words: [String]) -> CLICommand? {
        let said = [command] + words
        return all.filter { said.starts(with: $0.path) }.max { $0.path.count < $1.path.count }
    }
    /// AC-COVER B5: the file the words hand to the App (the last word of a `handsFile` command), for `dsctl` to copy.
    package static func handedFile(_ words: [String]) -> String? {
        guard let args = try? CLIArgs.parse(words), !args.flags.contains("--help"),
              let command = find(args.command, args.words), command.handsFile else { return nil }
        return args.words.dropFirst(command.path.count - 1).last
    }
    /// The words without their options, for when they do not parse.
    static func find(_ words: [String]) -> CLICommand? {
        let plain = words.filter { !$0.hasPrefix("--") }
        return find(plain.first ?? "", Array(plain.dropFirst()))
    }
}
