// AppMenuModel.swift — the menu of the icon in the menu bar or the notification area: what it says, and what choosing a line
// does. The systems draw a `TrayContent`; what only one of them has to say is `MenuParts`.
import DSConfig
import DSRuntime
import Foundation
import PAL

package struct MenuParts {
    /// The program's name, and its version when it is a packaged one.
    package let name: String, version: String?
    package let login: LoginParts
    package let openLogs: () -> Void
    /// Lines only this system has, and what choosing one does. Their ids begin with `MenuParts.own`.
    package let more: Part<MoreLines>
    /// What went wrong at this launch.
    package let notices: () -> [String]
    /// Has the system draw it. The Mac's asks for `content` when it opens and draws nothing here.
    package let show: (TrayContent) -> Void
    package let quit: () -> Void
    package static let own = "own."
    package struct MoreLines {
        package let lines: () -> [TrayItem], choose: (String) -> Void
        package init(lines: @escaping () -> [TrayItem], choose: @escaping (String) -> Void) { self.lines = lines; self.choose = choose }
    }
    package init(name: String, version: String?, login: LoginParts, openLogs: @escaping () -> Void, more: Part<MoreLines>, notices: @escaping () -> [String],
                 show: @escaping (TrayContent) -> Void, quit: @escaping () -> Void) {
        self.name = name; self.version = version; self.login = login; self.openLogs = openLogs; self.more = more
        self.notices = notices; self.show = show; self.quit = quit
    }
}

/// Starting with the session.
package struct LoginParts {
    package let state: () -> LoginItemState
    /// What the line says when the state is `unavailable`; nil: no line.
    package let unavailable: () -> String?
    /// Answers what went wrong.
    package let set: (Bool) -> String?
    /// The system's own list.
    package let settings: () -> Void
    /// Installing DS Control switches it on: what the page names as the default.
    package let byInstaller: Part<Void>
    package init(state: @escaping () -> LoginItemState, unavailable: @escaping () -> String?, set: @escaping (Bool) -> String?, settings: @escaping () -> Void, byInstaller: Part<Void>) {
        self.state = state; self.unavailable = unavailable; self.set = set; self.settings = settings; self.byInstaller = byInstaller
    }
}

/// On the engine.
package final class AppMenuModel {
    package enum Choice: String { case unlock, open, refresh, login, loginSettings, logs, quit }
    package struct Status: Equatable {
        package var link: String?, accepting = false, enabled = true, windowAvailable = true
        package init(link: String? = nil, accepting: Bool = false, enabled: Bool = true, windowAvailable: Bool = true) {
            self.link = link; self.accepting = accepting; self.enabled = enabled; self.windowAvailable = windowAvailable
        }
    }
    package struct Actions {
        package var unlock: () -> Void, open: () -> Void, refresh: (@escaping (Result<[String: Any], Error>) -> Void) -> Void
        package init(unlock: @escaping () -> Void, open: @escaping () -> Void, refresh: @escaping (@escaping (Result<[String: Any], Error>) -> Void) -> Void) {
            self.unlock = unlock; self.open = open; self.refresh = refresh
        }
    }
    private let parts: MenuParts, login: LoginSwitch, status: () -> Status, actions: Actions, problem: String?
    private var refreshed: String?, shown: TrayContent?

    /// `login`: the one the page has too. `problem`: what is wrong with the configuration file, for as long as this launch runs.
    package init(_ parts: MenuParts, login: LoginSwitch? = nil, problem: String?, status: @escaping () -> Status, actions: Actions) {
        self.parts = parts; self.login = login ?? LoginSwitch(parts.login); self.problem = problem; self.status = status; self.actions = actions
    }

    /// Something it says may have changed.
    package func update() {
        let now = content
        if now != shown { shown = now; parts.show(now) }
    }

    package var content: TrayContent {
        func item(_ choice: Choice, _ key: String, _ values: [String: Any] = [:]) -> TrayItem { TrayItem(id: choice.rawValue, title: L10n.t(key, values)) }
        let now = status()
        // Connected only once DS Control has it: one the system sees may be one of two, or given back.
        var items = [TrayItem(title: !now.accepting ? L10n.t("app.appMenu.disconnected.status")
                                : now.link.map { L10n.t("app.appMenu.connectedVia.status", ["label": $0]) } ?? L10n.t("app.appMenu.connected.status"))]
        if now.accepting {
            items.append(TrayItem(title: L10n.t(now.enabled ? "app.appMenu.desktop.on.status" : "app.appMenu.desktop.off.status")))
            // CFG-INPUT: always a way back in, whatever the system gestures are bound to.
            if !now.enabled { items.append(item(.unlock, "app.appMenu.desktop.enable.action")) }
        }
        if now.windowAvailable { items.append(item(.open, "app.appMenu.openWindow.action")) }
        items.append(item(.refresh, "app.appMenu.refresh.action"))
        if let refreshed { items.append(TrayItem(title: refreshed)) }
        items.append(.separator)
        let state = login.read()
        let line: String? = switch state {
        case .on: L10n.t("app.appMenu.login.enabled.status")
        case .off: L10n.t("app.appMenu.login.disabled.status")
        // Switched off in the system's own list: only there can it be switched on again.
        case .offBySystem: L10n.t("app.appMenu.login.pending.status")
        case .unavailable: parts.login.unavailable()
        }
        if let line {
            items += [TrayItem(id: Choice.login.rawValue, title: line, checked: state == .on), item(.loginSettings, "app.appMenu.login.open.action")]
            if let error = login.error, error != line { items.append(TrayItem(title: error)) }
            items.append(.separator)
        }
        if let more = parts.more.value { items += more.lines() + [.separator] }
        var wrong = [problem].compactMap { $0 } + parts.notices()
        if UsageRuntime.ready, !UsageRuntime.available { wrong.append(L10n.t("app.appMenu.usageLogStopped.status")) }
        items += wrong.map { TrayItem(title: $0) }
        items += [item(.logs, "app.appMenu.openLogs.action"),
                  TrayItem(title: L10n.t("app.appMenu.version.status", ["version": parts.version ?? L10n.t("app.diagnostics.version.development.name")])),
                  .separator, item(.quit, "app.appMenu.quit.action", ["app": parts.name])]
        return TrayContent(hint: L10n.t("app.appMenu.statusItem.hint", ["app": parts.name]), items: items)
    }

    package func choose(_ id: String) {
        guard let choice = Choice(rawValue: id) else {
            if id.hasPrefix(MenuParts.own) { parts.more.value?.choose(id); update() }
            return
        }
        switch choice {
        case .unlock: actions.unlock()
        case .open: actions.open()
        case .refresh: actions.refresh { [weak self] in self?.refreshed = Self.said($0); self?.update() }
        case .login: login.set(login.read() != .on)
        case .loginSettings: parts.login.settings()
        case .logs: parts.openLogs()
        case .quit: parts.quit(); return
        }
        update()
    }

    /// What came of looking for the controller and reading the configuration again.
    static func said(_ result: Result<[String: Any], Error>) -> String {
        switch result {
        case .success(let value):
            func outcome(_ part: String, _ otherwise: String) -> String { (value[part] as? [String: Any])?["outcome"] as? String ?? otherwise }
            let names = ["connected": "app.main.connected.name", "notDetected": "app.main.notDetected.name", "ambiguous": "app.main.ambiguous.name",
                         "failed": "app.main.failed.name", "reloaded": "app.main.reloaded.name", "retained": "app.main.retained.name"]
            func name(_ outcome: String) -> String { names[outcome].map { L10n.t($0) } ?? outcome }
            return L10n.t("app.main.refresh.result.status", ["link": name(outcome("connection", "failed")), "config": name(outcome("configuration", "retained"))])
        case .failure(let error):
            return L10n.t((error as? ConfigurationStore.Failure) == .busy ? "app.main.refresh.busy.status" : "app.main.refresh.notStarted.status")
        }
    }
}
