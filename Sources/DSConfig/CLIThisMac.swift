import Foundation

/// AC-COVER B8 (coverage.md §二 4): what this Mac has, which only the App can see — its microphones, with the fallback
/// the microphone lock turns to while the controller is away (`local.json`, this Mac only), and the browser extension.
package enum CLIThisMac {
    static let commands: [CLICommand] = [
        .read("microphones", "dsctl microphones", most: 0) { c in try microphones(c) },
        .read("web", "dsctl web", most: 0) { c in try web(c) },
        // `set mic-fallback` is longer than `set`, so it is this command (`CLICommands.find`): it is not in `config.json`.
        .act("set mic-fallback", "dsctl set mic-fallback <microphone>|none [--check]", options: ["--check"]) { c, done in done(try fallback(c)) },
    ]

    // MARK: Microphones

    static func mics(_ c: CLICall) throws -> CLIMicrophoneService { try c.service(CLIMicrophoneService.self, for: L10n.t("cli.mic.what.label")) }

    static func microphones(_ c: CLICall) throws -> CLIReply {
        let m = try mics(c).microphones
        var lines: [String] = []
        guard m.loaded else { return CLIReply(lines: [L10n.t("cli.mic.notLoaded.status")]) }
        let current = m.devices.first { $0.uid == m.current }
        lines.append(L10n.t("cli.mic.title", ["count": m.devices.count, "input": current?.name ?? L10n.t("cli.mic.noInput.label")]))
        lines.append("")
        var rows: [[String]] = []
        for d in m.devices {
            var marks: [String] = []
            if d.controller { marks.append(L10n.t("cli.mic.controller.label")) }
            if d.uid == m.current { marks.append(L10n.t("cli.mic.input.label")) }
            if d.uid == m.fallback { marks.append(L10n.t("cli.mic.fallback.label")) }
            rows.append([d.name, marks.joined(separator: " · ")])
        }
        lines += CLIText.columns(rows, indent: "  ")
        if let stuck = m.stuckSeconds { lines.append("  " + L10n.t("cli.mic.stuck.status", ["seconds": stuck])) }
        lines.append("")
        lines.append(c.current.dictation.micLock ? L10n.t("cli.mic.lockOn.status") : L10n.t("cli.mic.lockOff.status"))
        if let uid = m.fallback {
            let name = m.devices.first { $0.uid == uid }?.name
            lines.append(name.map { L10n.t("cli.mic.fallbackIs.status", ["name": $0]) } ?? L10n.t("cli.mic.fallbackAway.status", ["uid": uid]))
        } else {
            lines.append(L10n.t("cli.mic.fallbackNone.status"))
        }
        lines.append(L10n.t("cli.mic.change.hint"))
        return CLIReply(lines: lines, data: ["devices": m.devices.map { ["uid": $0.uid, "name": $0.name, "controller": $0.controller] },
                                             "input": m.current ?? NSNull(), "fallback": m.fallback ?? NSNull(), "lock": c.current.dictation.micLock])
    }

    /// `set mic-fallback <name>|none`: a microphone by its name (any case) or its id, or one name it alone contains.
    static func fallback(_ c: CLICall) throws -> CLIReply {
        let text = c.rest.joined(separator: " ")
        guard !text.isEmpty else { throw CLIProblem.usage("set mic-fallback") }
        let service = try mics(c), m = service.microphones
        func name(_ uid: String?) -> String {
            guard let uid else { return "none" }
            return m.devices.first { $0.uid == uid }?.name ?? uid
        }
        var chosen: CLIMicrophone?
        if text.lowercased() != "none" {
            let lower = text.lowercased()
            let named = m.devices.filter { $0.uid == text || $0.name.lowercased() == lower }
            let near = named.isEmpty ? m.devices.filter { $0.name.lowercased().contains(lower) } : named
            guard near.count == 1 else {
                let code = near.isEmpty ? "NO_DEVICE" : "SEVERAL"
                let first = near.isEmpty ? L10n.t("cli.mic.none.error", ["name": text]) : L10n.t("cli.mic.several.error", ["name": text])
                throw CLIProblem(code, subject: text, [first] + (near.isEmpty ? m.devices : near).map { "  " + $0.name } + [L10n.t("cli.mic.list.hint")])
            }
            chosen = near[0]
            if near[0].controller {
                throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.mic.isController.error"), L10n.t("cli.mic.isController.hint")])
            }
        }
        guard chosen?.uid != m.fallback else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = L10n.t("cli.mic.fallbackChanged.status", ["was": name(m.fallback), "now": chosen?.name ?? "none"])
        var notes: [String] = []
        if !c.current.dictation.micLock, chosen != nil { notes.append(L10n.t("cli.mic.lockOffNote.status")) }
        if c.args.check { return CLIHandoff.checked(line, notes) }
        service.setMicFallback(chosen?.uid)
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + line] + notes.map { "  " + $0 }
                        + [L10n.t("cli.undo.hint", ["command": "dsctl set mic-fallback " + CLISpell.quoted(name(m.fallback))])],
                        data: ["fallback": chosen?.uid ?? NSNull()])
    }

    // MARK: Browser extension

    static func web(_ c: CLICall) throws -> CLIReply {
        let w = try c.service(CLIWebService.self, for: L10n.t("cli.web.what.label")).webState
        var lines: [String] = []
        if w.connected.isEmpty { lines.append(L10n.t("cli.web.off.title")) }
        for peer in w.connected { lines.append(L10n.t("cli.web.on.title", ["browser": peer.browser, "version": peer.version])) }
        if w.browsers.isEmpty { lines.append(L10n.t("cli.web.noBrowser.status")) }
        else {
            let names = w.browsers.map { $0.ready ? $0.name : L10n.t("cli.web.notReady.label", ["browser": $0.name]) }
            lines.append(L10n.t("cli.web.browsers.status", ["list": names.joined(separator: " · ")]))
            if w.browsers.contains(where: { !$0.ready }) { lines.append("  " + L10n.t("cli.web.notReady.hint")) }
        }
        let picks = CLIKeys.uses(.system_webHints, in: c.current).map(\.phrase)
        lines.append(picks.isEmpty ? L10n.t("cli.web.pickNone.status") : L10n.t("cli.web.pick.status", ["places": picks.joined(separator: ", ")]))
        lines.append(L10n.t("cli.web.colour.status", ["colour": c.current.appearance.web]))
        if w.connected.isEmpty, !w.browsers.isEmpty, let row = CLIHumanOnly.row("browser-extension") {
            lines.append(L10n.t("cli.web.install.hint", ["place": row.whereEnglish]))
            if let shown = row.whereShown(c.ui) { lines.append("  " + L10n.t("cli.handoff.shown.hint", ["place": shown])) }
            if w.folder == nil { lines.append("  " + L10n.t("cli.web.noFolder.status")) }
        }
        return CLIReply(lines: lines, data: ["connected": w.connected.map { ["browser": $0.browser, "version": $0.version] },
                                             "browsers": w.browsers.map { ["name": $0.name, "ready": $0.ready] },
                                             "pick": picks, "colour": c.current.appearance.web])
    }
}

package struct CLIMicrophone: Equatable {
    package var uid: String, name: String
    /// The controller's own (USB, or DS Control's Bluetooth microphone).
    package var controller: Bool
    package init(uid: String, name: String, controller: Bool = false) { self.uid = uid; self.name = name; self.controller = controller }
}
package struct CLIMicrophones {
    package var devices: [CLIMicrophone]
    /// The system input's id, and the fallback's (`local.json` microphone.fallback).
    package var current: String?, fallback: String?
    /// macOS has listed them once.
    package var loaded: Bool
    /// Seconds since macOS's audio service stopped answering, nil while it answers.
    package var stuckSeconds: Int?
    package init(devices: [CLIMicrophone], current: String? = nil, fallback: String? = nil, loaded: Bool = true, stuckSeconds: Int? = nil) {
        self.devices = devices; self.current = current; self.fallback = fallback; self.loaded = loaded; self.stuckSeconds = stuckSeconds
    }
}
/// The App's microphone lock (`MicrophoneLock.shared`).
package protocol CLIMicrophoneService {
    var microphones: CLIMicrophones { get }
    /// nil: none.
    func setMicFallback(_ uid: String?)
}

package struct CLIWebState {
    /// The browsers the extension is connected from, with its version.
    package var connected: [(browser: String, version: String)]
    /// The Chrome-family browsers on this Mac; `ready` when DS Control's host file is in it.
    package var browsers: [(name: String, ready: Bool)]
    /// The unpacked extension's folder, nil when neither the installer's copy nor the App's is there.
    package var folder: String?
    package init(connected: [(browser: String, version: String)], browsers: [(name: String, ready: Bool)], folder: String?) {
        self.connected = connected; self.browsers = browsers; self.folder = folder
    }
}
/// The App's link to the browser extension (`WebControl.shared`).
package protocol CLIWebService {
    var webState: CLIWebState { get }
}
