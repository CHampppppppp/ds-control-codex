import Foundation

/// PICK-AGENT + AGENT-WEB: `dsctl agent` (read-only permissions view) and `dsctl pick` (list visible elements of the
/// frontmost app or Chrome tab, act on one, fill/insert text, scroll, run a short script, or cancel). Registration and
/// parsing only: the words come from `PickRegistry` and `PickSteps`, the replies from `PickDescriber`.
package enum CLIPick {
    static let commands: [CLICommand] = [
        .act("agent", "dsctl agent", changesConfig: false) { c, done in try showAgent(c, done: done) },
        .act("pick", "dsctl pick [word] [--kind K] [--page N] [--refresh] [--app A]  |  dsctl pick <id>… [action [text]] [--why T] [--no-refresh] [--app A]",
             options: ["--kind", "--page", "--refresh", "--no-refresh", "--why", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runPick(c, done: done)
        },
        .act("pick list", "dsctl pick list [word] [--kind K] [--page N] [--refresh] [--app A]",
             options: ["--kind", "--page", "--refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runList(c, service: pickService(c), done: done)
        },
        .act("pick show", "dsctl pick show <id> [--app A]", options: ["--app"], most: 1, changesConfig: false, screenAct: true) { c, done in
            try runShow(c, done: done)
        },
        .act("pick read", "dsctl pick read [word] [--page N] [--app A]", options: ["--page", "--app"], most: 1, changesConfig: false, screenAct: true) { c, done in
            try runRead(c, done: done)
        },
        .act("pick target", "dsctl pick target [app|previous|clear]", most: 1, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            try runTarget(c, done: done)
        },
        .act("pick fill", "dsctl pick fill <text> [--why T] [--no-refresh] [--app A]",
             options: ["--why", "--no-refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runFocusedInput(c, action: "fill", done: done)
        },
        .act("pick insert", "dsctl pick insert <text> [--why T] [--no-refresh] [--app A]",
             options: ["--why", "--no-refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runFocusedInput(c, action: "insert", done: done)
        },
        .act("pick scroll", "dsctl pick scroll [down|up|left|right] [pages] [--in ID] [--why T] [--app A]",
             options: ["--why", "--in", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runScroll(c, done: done)
        },
        .act("pick keys", "dsctl pick keys <combo>… [--why T] [--no-refresh] [--app A]",
             options: ["--why", "--no-refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runInput(c, usage: "pick keys", done: done) { try PickSteps.keys(c.rest, usage: "pick keys") }
        },
        .act("pick type", "dsctl pick type <text> [--why T] [--no-refresh] [--app A]",
             options: ["--why", "--no-refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runInput(c, usage: "pick type", done: done) { try PickSteps.typed(c.rest.joined(separator: " "), usage: "pick type") }
        },
        .act("pick clipboard", "dsctl pick clipboard [word] [--page N]  |  dsctl pick clipboard set <text> [--why T] [--app A]",
             options: ["--page", "--why", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runClipboard(c, done: done)
        },
        .act("pick run", "dsctl pick run <file|-> [--why T] [--step-delay S] [--no-refresh] [--app A]",
             options: ["--why", "--step-delay", "--no-refresh", "--app"], changesConfig: false, screenAct: true) { c, done in
            try runScript(c, done: done)
        },
        .act("pick cancel", "dsctl pick cancel", most: 0, readsFile: false, changesConfig: false, screenAct: true) { c, done in
            let cancelled = try pickService(c).pickCancel()
            let line = L10n.t(cancelled ? "cli.pick.cancelled.status" : "cli.pick.nothingToCancel.status")
            done(CLIReply(code: cancelled ? "OK" : "UNCHANGED", lines: [line], data: ["cancelled": cancelled]))
        },
    ]

    /// Kept for callers in the App and the wire: an element id is `<generation>:<index>` (`PickVocabulary`).
    package static func isElementID(_ word: String) -> Bool { PickVocabulary.isElementID(word) }

    /// Kept for callers in the App's tests: the reply after acting (`PickDescriber.outcome`).
    package static func formatOutcome(_ outcome: CLIPickOutcome, requestedIds: [String], app: String? = nil) -> CLIReply {
        PickDescriber.outcome(outcome, requestedIds: requestedIds, app: app)
    }

    private static func pickService(_ call: CLICall) throws -> CLIPickService {
        try call.service(CLIPickService.self, for: L10n.t("cli.pick.what.label"))
    }

    /// The reply in the request's language, once the App answers.
    private static func reply(_ done: @escaping (CLIReply) -> Void, _ make: @escaping () -> CLIReply) {
        L10n.using(CLIEngine.language) { done(make()) }
    }

    /// "Same page": asks the App what the person changed since the Agent's last call (nothing is read when the person
    /// did nothing), runs `call`, and opens its reply with that section. A refusal saying the person changed, or is
    /// still changing, the screen (`PickRegistry.personDiffCodes`) asks once more, so it carries what changed meanwhile.
    ///
    /// GO-3: the screen lock is the gate (every call refused `SCREEN_LOCKED` while it lasts, `locked` words the
    /// refusal), and every reply ends with the status line (`@`), read once the call has answered.
    static func sharingPage(_ service: CLIPickService, _ done: @escaping (CLIReply) -> Void,
                            locked: ((CLIProblem) -> CLIReply)? = nil,
                            _ call: @escaping (_ answer: @escaping (CLIReply) -> Void) -> Void) {
        service.pickState { gate in
            if let gate, gate.locked {
                let problem = CLIProblem(PickRegistry.screenLockedCode, subject: "pick", [
                    L10n.t("cli.go.err.screenLocked.error"), L10n.t("cli.go.screenLocked.hint"),
                ])
                reply(done) { PickDescriber.withState(gate, (locked ?? { .refused($0, write: false) })(problem)) }
                return
            }
            let unlocked = gate?.unlockedSinceLastCall == true
            let stated: (CLIReply) -> Void = { answer in
                service.pickState { now in reply(done) { PickDescriber.withState(now ?? gate, answer, unlocked: unlocked) } }
            }
            service.pickPersonChanges { before in
                call { answer in
                    guard PickRegistry.personDiffCodes.contains(answer.code) else { stated(PickDescriber.withPerson(before, answer)); return }
                    service.pickPersonChanges { during in
                        let both = before.map { earlier in during.map(earlier.followed(by:)) ?? earlier } ?? during
                        stated(PickDescriber.withPerson(both, answer))
                    }
                }
            }
        }
    }

    /// A failed read: the App's reason, then the next step.
    private static func readRefusal(_ err: CLIPickListError, subject: String, app: String?) -> CLIReply {
        .refused(CLIProblem(err.code, subject: subject, [err.reason, PickDescriber.nextStep(for: err.code, app: app)].compactMap { $0 }), write: false)
    }

    // MARK: `dsctl agent`

    static func showAgent(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        if call.rest == ["help"] { return done(CLIHelp.help("agent")) }
        // Any other word (`dsctl agent direct`, `dsctl agent level open`) tries to change Agent permissions: `HUMAN_ONLY`.
        if !call.rest.isEmpty {
            throw CLIHumanOnly.refusal("agent-permissions", ui: call.ui, tried: (["agent"] + call.rest).joined(separator: " "))
        }
        let versions = ToolVersions(history: call.host.history, current: call.current.version)
        let version = versions.display(versions.currentName, now: call.now)
        if let service = call.host as? CLIPickService {
            service.agentStatusSnapshot { snap in reply(done) { PickDescriber.agentStatus(snap, version: version) } }
            return
        }
        // Offline: the configured tiers as they are, without inventing a confirmed baseline.
        let cfg = call.current.agent
        let front = call.host.runtime.frontApp
        let isSelf = front == Configuration.selfApp
        let resolved = cfg.resolve(bundle: isSelf ? nil : front, domain: nil)
        let snap = CLIAgentStatusSnapshot(
            configured: cfg, confirmed: cfg, looser: [], frontBundle: front, frontName: front.map(CLISpell.appName),
            frontDomain: nil, frontEffective: resolved.tier, frontSource: resolved.source,
            confirmedKnown: false, frontPickable: front != nil && !isSelf
        )
        done(PickDescriber.agentStatus(snap, offline: !call.host.runtime.running, version: version))
    }

    // MARK: Reading the screen

    static func runPick(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        if let first = call.rest.first {
            if PickVocabulary.isElementID(first) { return try runAct(call, service: service, done: done) }
            if PickVocabulary.isMalformedElementID(first) { throw PickSteps.badID(first, usage: "pick") }
        }
        try runList(call, service: service, done: done)
    }

    private static func runList(_ call: CLICall, service: CLIPickService, done: @escaping (CLIReply) -> Void) throws {
        if call.args.values["--why"] != nil {
            throw PickSteps.refuse("USAGE", "--why", L10n.t("cli.pick.whyListOnlyAct.error"), usage: "pick")
        }
        if call.args.flags.contains("--no-refresh") {
            throw PickSteps.refuse("USAGE", "--no-refresh", L10n.t("cli.pick.listOptionOnAct.error", ["option": "--no-refresh"]), usage: "pick")
        }
        if call.rest.count > 1 { throw PickSteps.refuse("USAGE", call.rest[1], L10n.t("cli.pick.tooManyWords.error"), usage: "pick") }
        let query = call.rest.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        var kinds: [String] = []
        if let raw = call.args.values["--kind"] {
            kinds = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            if let bad = kinds.first(where: { !PickRegistry.kinds.contains($0) }) {
                throw PickSteps.refuse("BAD_VALUE", bad, L10n.t("cli.pick.badKind.error", ["kind": bad]), usage: "pick",
                                       hint: L10n.t("cli.pick.kinds.hint", ["list": PickRegistry.listed(PickRegistry.kinds)]))
            }
        }
        let page = call.args.page ?? 1, app = call.args.app
        let kindSet: Set<String>? = call.args.values["--kind"] == nil ? nil : Set(kinds)
        sharingPage(service, done) { done in
            service.pickList(refresh: call.args.flags.contains("--refresh"), app: app) { result in
                switch result {
                case .failure(let err): reply(done) { readRefusal(err, subject: "pick", app: app) }
                case .success(let snap):
                    hiddenMatch(service, snap: snap, query: query, kinds: kindSet, app: app) { hidden in
                        reply(done) { PickDescriber.list(snap, query: query, kinds: kindSet, kindOrder: kinds, page: page, hidden: hidden) }
                    }
                }
            }
        }
    }

    /// A search that lists nothing on a page with scroll areas: one read of the page's text says whether the word is in
    /// an area's hidden part (and which area). Anything else answers nil at once, without reading.
    private static func hiddenMatch(_ service: CLIPickService, snap: CLIPickSnapshot, query: String?, kinds: Set<String>?, app: String?,
                                    _ done: @escaping (String?) -> Void) {
        guard let query, !query.isEmpty, !snap.scrollAreas.isEmpty,
              PickFacts.filter(snap.elements, query: query, kinds: kinds).isEmpty else { done(nil); return }
        service.pickRead(app: app) { result in
            switch result {
            case .success(let read): done(PickFacts.hiddenMatch(query, lines: read.lines, areas: snap.scrollAreas))
            // The list itself stands; the reply then only lists the areas (no claim about where the word is).
            case .failure: done(nil)
            }
        }
    }

    static func runShow(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        guard let id = call.rest.first else { throw CLIProblem("USAGE", subject: "pick show", [CLIHelp.usageLine("pick show")]) }
        guard PickVocabulary.isElementID(id) else { throw PickSteps.badID(id, usage: "pick show") }
        sharingPage(service, done) { done in
            service.pickList(refresh: false, app: call.args.app) { result in
                reply(done) {
                    switch result {
                    case .failure(let err): return readRefusal(err, subject: id, app: call.args.app)
                    case .success(let snap):
                        guard let el = snap.elements.first(where: { $0.id == id }) else {
                            return .refused(CLIProblem("STALE_ELEMENT", subject: id, [
                                L10n.t("cli.pick.show.notFound.error", ["id": id]), L10n.t("cli.pick.stale.hint"),
                            ]), write: false)
                        }
                        return PickDescriber.show(el, in: snap)
                    }
                }
            }
        }
    }

    static func runRead(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        let query = call.rest.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = call.args.page ?? 1, app = call.args.app
        sharingPage(service, done) { done in
            service.pickRead(app: app) { result in
                reply(done) {
                    switch result {
                    case .failure(let err): return readRefusal(err, subject: "pick read", app: app)
                    case .success(let read): return PickDescriber.read(read, query: query, page: page, app: app)
                    }
                }
            }
        }
    }

    static func runTarget(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        let arg = call.rest.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clear = ["clear", "none", "auto"].contains(arg?.lowercased() ?? "")
        let query = clear ? nil : arg
        sharingPage(service, done) { done in
            service.pickTarget(query: query, clear: clear) { result in
                reply(done) {
                    switch result {
                    case .failure(let err): return .refused(CLIProblem(err.code, subject: arg ?? "pick target", [err.reason]), write: false)
                    case .success(let info): return PickDescriber.target(info, action: clear ? "cleared" : (query != nil ? "pinned" : "status"))
                    }
                }
            }
        }
    }

    // MARK: Acting

    private static func runAct(_ call: CLICall, service: CLIPickService, done: @escaping (CLIReply) -> Void) throws {
        let listOnly = ["--kind", "--refresh"].filter(call.args.given.contains) + (call.args.page != nil ? ["--page"] : [])
        if let option = listOnly.first {
            throw PickSteps.refuse("USAGE", option, L10n.t("cli.pick.listOptionOnAct.error", ["option": option]), usage: "pick")
        }
        let step = try PickSteps.act(call.rest, usage: "pick")
        let request = CLIPickActRequest(ids: step.ids, action: step.action, text: step.text, why: try PickSteps.why(call.args.values["--why"], usage: "pick"),
                                        agent: call.request.agent, noRefresh: call.args.flags.contains("--no-refresh"), app: call.args.app)
        sharingPage(service, done) { done in
            service.pickAct(request, onProgress: call.onProgress) { outcome in
                reply(done) { PickDescriber.outcome(outcome, requestedIds: step.ids, app: call.args.app) }
            }
        }
    }

    /// `pick fill` / `pick insert`: the text goes into the input that has focus now.
    private static func runFocusedInput(_ call: CLICall, action: String, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        let usage = "pick \(action)"
        let text = try PickSteps.inputText(call.rest.joined(separator: " "), action: action, usage: usage)
        let request = CLIPickActRequest(ids: [], action: action, text: text, useFocusedInput: true, why: try PickSteps.why(call.args.values["--why"], usage: usage),
                                        agent: call.request.agent, noRefresh: call.args.flags.contains("--no-refresh"), app: call.args.app)
        sharingPage(service, done) { done in
            service.pickAct(request, onProgress: call.onProgress) { outcome in
                reply(done) { PickDescriber.outcome(outcome, requestedIds: [], app: call.args.app) }
            }
        }
    }

    private static func runScroll(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let service = try pickService(call)
        let step = try PickSteps.scroll(call.rest, usage: "pick scroll")
        let request = CLIPickScrollRequest(direction: step.direction, pages: step.pages, why: try PickSteps.why(call.args.values["--why"], usage: "pick scroll"),
                                           agent: call.request.agent, app: call.args.app,
                                           within: try PickSteps.within(call.args.values[PickRegistry.scrollAreaOption], usage: "pick scroll"))
        sharingPage(service, done) { done in
            service.pickScroll(request, onProgress: call.onProgress) { outcome in
                reply(done) { PickDescriber.outcome(outcome, requestedIds: ["scroll:\(step.direction)"], app: call.args.app) }
            }
        }
    }

    /// `pick keys` / `pick type` / `pick clipboard set`: a step with no element, announced and decided like any other.
    private static func runInput(_ call: CLICall, usage: String, done: @escaping (CLIReply) -> Void, _ parse: () throws -> CLIPickInput) throws {
        let service = try pickService(call)
        let input = try parse()
        let request = CLIPickInputRequest(input: input, why: try PickSteps.why(call.args.values["--why"], usage: usage),
                                          agent: call.request.agent, noRefresh: call.args.flags.contains("--no-refresh"), app: call.args.app)
        sharingPage(service, done) { done in
            service.pickInput(request, onProgress: call.onProgress) { outcome in
                reply(done) { PickDescriber.outcome(outcome, requestedIds: [input.word], app: call.args.app) }
            }
        }
    }

    /// `pick clipboard [word] [--page N]` reads the clipboard; `pick clipboard set <text>` writes it.
    private static func runClipboard(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        let usage = "pick clipboard"
        if call.rest.first?.lowercased() == PickRegistry.clipboardSetWord {
            if call.args.page != nil { throw PickSteps.refuse("USAGE", "--page", L10n.t("cli.pick.listOptionOnAct.error", ["option": "--page"]), usage: usage) }
            try runInput(call, usage: usage, done: done) { try PickSteps.clipboardText(call.rest.dropFirst().joined(separator: " "), usage: usage) }
            return
        }
        for option in ["--why", "--app"] where call.args.given.contains(option) {
            throw PickSteps.refuse("USAGE", option, L10n.t("cli.pick.clipboard.setOnly.error", ["option": option]), usage: usage)
        }
        if call.rest.count > 1 { throw PickSteps.refuse("USAGE", call.rest[1], L10n.t("cli.pick.tooManyWords.error"), usage: usage) }
        let service = try pickService(call)
        let query = call.rest.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = call.args.page ?? 1
        sharingPage(service, done) { done in
            service.pickClipboard { result in
                reply(done) {
                    switch result {
                    case .failure(let err): return readRefusal(err, subject: usage, app: nil)
                    case .success(let board): return PickDescriber.clipboard(board, query: query, page: page)
                    }
                }
            }
        }
    }

    private static func runScript(_ call: CLICall, done: @escaping (CLIReply) -> Void) throws {
        guard call.rest.count == 1 else { throw CLIProblem("USAGE", subject: call.rest.first ?? "pick run", [CLIHelp.usageLine("pick run")]) }
        let why = try PickSteps.why(call.args.values["--why"], usage: "pick run")
        let stepDelay = try PickSteps.stepDelay(call.args.values["--step-delay"], usage: "pick run")
        guard let lines = call.request.lines else { throw CLIProblem("USAGE", subject: call.rest[0], [CLIHelp.usageLine("pick run")]) }
        let steps = try parseScriptLines(lines, defaultWhy: why)
        let service = try pickService(call)
        let request = CLIPickRunRequest(steps: steps, why: why, stepDelay: stepDelay, noRefresh: call.args.flags.contains("--no-refresh"),
                                        agent: call.request.agent, app: call.args.app)
        sharingPage(service, done) { done in
            service.pickRun(request, onProgress: call.onProgress) { outcome in
                reply(done) { PickDescriber.outcome(outcome, requestedIds: ["run"], app: call.args.app) }
            }
        }
    }
}
