import Foundation

/// PICK-EGO collaboration ("same page"): what the person did since the Agent's last `dsctl pick` call, as the next reply
/// tells it. The person and the Agent share one screen; the Agent is told what changed under it and by whom.

/// One action the person took through DS Control's own path (pad pick, Vimium), recorded with actor = person.
package struct CLIPickPersonAction: Equatable {
    /// `press`, `focus`, `menu`, `scroll`, `back`, `tab`.
    package var kind: String
    /// The element's name, when the action had one.
    package var label: String?
    /// The app (or page) it happened in.
    package var target: String?
    /// The same action repeated in a row (a scroll burst) is one entry.
    package var count: Int

    package init(kind: String, label: String? = nil, target: String? = nil, count: Int = 1) {
        self.kind = kind
        self.label = label
        self.target = target
        self.count = count
    }
}

/// The person's changes since the Agent's last call. Nil in a reply: the person did nothing (and nothing was read).
package struct CLIPickPersonChanges: Equatable {
    /// The person's recorded actions, oldest first, at most `PickRegistry.maxPersonActions`.
    package var actions: [CLIPickPersonAction]
    /// All recorded actions, shown or not.
    package var actionsTotal: Int
    /// Mouse and keyboard events (counted only; never what was typed).
    package var inputCount: Int
    /// The apps that were in front while the person used the mouse or keyboard.
    package var inputApps: [String]
    /// The front app at the Agent's last call and now, when it changed.
    package var frontBefore: String?
    package var frontAfter: String?
    /// The Agent's last snapshot against a read made now (nil: nothing to compare, or the read failed).
    package var delta: CLIPickDelta?
    /// Why the screen could not be read now (no silent fallback).
    package var readFailure: String?

    package init(actions: [CLIPickPersonAction] = [], actionsTotal: Int = 0, inputCount: Int = 0, inputApps: [String] = [],
                 frontBefore: String? = nil, frontAfter: String? = nil, delta: CLIPickDelta? = nil, readFailure: String? = nil) {
        self.actions = actions
        self.actionsTotal = actionsTotal
        self.inputCount = inputCount
        self.inputApps = inputApps
        self.frontBefore = frontBefore
        self.frontAfter = frontAfter
        self.delta = delta
        self.readFailure = readFailure
    }

    /// The front app changed between the Agent's last call and now.
    package var frontChanged: Bool { frontAfter != nil && frontBefore != frontAfter }

    /// `self` (earlier) followed by `later`: actions and inputs add up; the screen is the later read.
    package func followed(by later: CLIPickPersonChanges) -> CLIPickPersonChanges {
        let actions = self.actions + later.actions
        var apps = inputApps
        for app in later.inputApps where !apps.contains(app) { apps.append(app) }
        return CLIPickPersonChanges(
            actions: Array(actions.suffix(PickRegistry.maxPersonActions)), actionsTotal: actionsTotal + later.actionsTotal,
            inputCount: inputCount + later.inputCount, inputApps: apps,
            frontBefore: frontBefore ?? later.frontBefore, frontAfter: later.frontAfter ?? frontAfter,
            delta: later.delta ?? delta, readFailure: later.delta == nil ? (later.readFailure ?? readFailure) : nil)
    }
}
