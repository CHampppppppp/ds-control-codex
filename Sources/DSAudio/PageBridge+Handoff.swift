// XP-307: the link to another computer (`Handoff`, DSRuntime), as the page sets it up. Its fields, checks and answers
// predate the configuration and are unchanged (they were ds-pad's AppBridge+Settings.swift); the runtime is the app's
// `PageSystem.handoff`.
import DSConfig
import DSRuntime
import Foundation

extension PageBridge {
    package static let handoffCommands: [String: Command] = [
        "setHandoff": .init(["passphrase", "edge", "host"]) { request in
            // null keeps the stored passphrase, "" turns the link off. It stays in the app's own settings (never a
            // configuration file), and no status carries it: the page asks for it only to copy it (`handoffPassphrase`).
            let payload = request.payload
            let phrase = payload["passphrase"] as? String
            let host = payload["host"] as? String
            if let handoff = system(request).handoff,
               payload["passphrase"] is NSNull || phrase != nil, payload["host"] is NSNull || host != nil,
               let edge = (payload["edge"] as? String).flatMap(Handoff.Edge.init(rawValue:)),
               handoff.configure(passphrase: phrase, edge: edge, host: host?.trimmingCharacters(in: .whitespaces)) {
                request.finish(true, handoff.status)
            } else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.handoff.error", ["min": Handoff.Runtime.minimumPassphrase]))
            }
        },
        "setComputers": .init(["computers"]) { request in
            // HOP-WHEEL: the whole wheel of computers, this one included: added, removed, moved, renamed. The answer is the
            // status, with every computer on the place it got.
            let rows = request.payload["computers"] as? [[String: Any]]
            let computers = rows?.compactMap { row -> HopComputer? in
                guard let key = row["key"] as? String else { return nil }
                return HopComputer(key: key, name: row["name"] as? String, symbol: row["symbol"] as? String, slot: (row["slot"] as? String).flatMap(WheelSlot.init(rawValue:)))
            }
            guard let handoff = system(request).handoff, let rows, let computers, rows.count == computers.count, handoff.setComputers(computers) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.computers.error")); return
            }
            request.finish(true, handoff.status)
        },
        "handoffPassphrase": .init([]) { request in
            // SETTINGS-REACH: the page's copy button, on the press. dsctl and Agents have no way to it (CLIHumanOnly).
            guard let handoff = system(request).handoff, handoff.enabled else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.handoffReconnect.error")); return
            }
            request.finish(true, ["passphrase": handoff.phrase])
        },
        "reconnectHandoff": .init([]) { request in
            // HANDOFF-RECONNECT: start the link again with what is stored; the answer is the status, and the page
            // shows why it does not link as the next status arrives.
            guard let handoff = system(request).handoff, handoff.reconnect() else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.handoffReconnect.error")); return
            }
            request.finish(true, handoff.status)
        },
    ]
}
