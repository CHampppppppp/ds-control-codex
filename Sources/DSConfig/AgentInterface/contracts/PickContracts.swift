import Foundation

// The data `dsctl pick` and the App's pick service exchange (`DSConfig` ↔ `ds-pad`). Data only: the few static
// members kept here forward to `domain/` for callers in the App.

package struct CLIPickScrollHint: Equatable {
    package var scrollY: Int?
    package var viewportHeight: Int?
    package var contentHeight: Int?
    package var verticalFraction: Double?
    package var moreAbove: Bool
    package var moreBelow: Bool

    package init(scrollY: Int? = nil, viewportHeight: Int? = nil, contentHeight: Int? = nil, verticalFraction: Double? = nil,
                 moreAbove: Bool = false, moreBelow: Bool = false) {
        self.scrollY = scrollY
        self.viewportHeight = viewportHeight
        self.contentHeight = contentHeight
        self.verticalFraction = verticalFraction
        self.moreAbove = moreAbove
        self.moreBelow = moreBelow
    }
}

/// A box other than the page that scrolls and has more content in some direction (web: CSS overflow and scroll size,
/// largest visible part first). Its id is from the elements' id space: `dsctl pick scroll --in <id>` scrolls it.
package struct CLIPickScrollArea: Equatable {
    package var id: String
    /// Its accessible name, else the nearest named dialog, region, landmark or heading; empty when there is none.
    package var label: String
    /// Its visible part: [left, top, width, height] in the snapshot's coordinates.
    package var rect: [Double]
    /// How many of its own pages are left in each direction (0: none).
    package var pagesAbove: Double
    package var pagesBelow: Double
    package var pagesLeft: Double
    package var pagesRight: Double

    package var moreAbove: Bool { pagesAbove > 0 }
    package var moreBelow: Bool { pagesBelow > 0 }
    package var moreLeft: Bool { pagesLeft > 0 }
    package var moreRight: Bool { pagesRight > 0 }

    package init(id: String, label: String, rect: [Double], pagesAbove: Double = 0, pagesBelow: Double = 0,
                 pagesLeft: Double = 0, pagesRight: Double = 0) {
        self.id = id; self.label = label; self.rect = rect
        self.pagesAbove = pagesAbove; self.pagesBelow = pagesBelow; self.pagesLeft = pagesLeft; self.pagesRight = pagesRight
    }
}

package struct CLIPickElement: Equatable {
    package var id: String
    package var kind: String
    package var label: String
    package var position: String
    package var rect: [Double]   // [left, top, width, height] in global screen points
    package var actions: [String]
    package var focused: Bool
    package var href: String?
    package var valuePreview: String?
    /// Full (non-truncated) value for `dsctl pick show <id>`, strictly masked for secure fields.
    package var fullValue: String?
    /// Semantic UI state (`"selected"`, `"checked"`, `"unchecked"`).
    package var state: String?
    /// A field's surroundings: the nearest named group, dialog, region or landmark (web), so neighbouring dropdowns
    /// with similar names are told apart. Nil when there is none or it repeats the label.
    package var context: String?
    /// Same-document / same-window element identity across refreshes (`AXIdentity` on macOS, `WeakMap` `nodeId` on Web).
    package var nodeIdentity: Int?
    /// Post-`fill`/`insert` live readback outcome (`"exact"`, `"transformed"`, `"unchanged"`, or `"unverified"`).
    package var fillStatus: String?
    /// What the adapter reported about the action on this element, in words (matched option, read-back, how a
    /// fallback went). Empty for listed elements.
    package var actionNotes: [String] = []

    package init(id: String, kind: String, label: String, position: String, rect: [Double], actions: [String],
                 focused: Bool = false, href: String? = nil, valuePreview: String? = nil, fullValue: String? = nil,
                 state: String? = nil, nodeIdentity: Int? = nil, fillStatus: String? = nil) {
        self.id = id
        self.kind = kind
        self.label = label
        self.position = position
        self.rect = rect
        self.actions = actions
        self.focused = focused
        self.href = href
        self.valuePreview = valuePreview
        self.fullValue = fullValue
        self.state = state
        self.nodeIdentity = nodeIdentity
        self.fillStatus = fillStatus
    }

    package static var maxFullValueChars: Int { PickRegistry.maxFullValueChars }
    package static func stripZeroWidth(_ raw: String) -> String { PickMasking.stripZeroWidth(raw) }
    package static func maskedValuePreview(_ raw: String?, secure: Bool) -> String? { PickMasking.preview(raw, secure: secure) }
    package static func maskedFullValue(_ raw: String?, secure: Bool) -> String? { PickMasking.full(raw, secure: secure) }
    package static func position(midX: Double, midY: Double, windowX: Double, windowY: Double, windowWidth: Double, windowHeight: Double) -> String {
        PickPosition.of(midX: midX, midY: midY, windowX: windowX, windowY: windowY, windowWidth: windowWidth, windowHeight: windowHeight)
    }
}

package struct CLIPickSnapshot: Equatable {
    package var source: String   // "app" | "web"
    package var appBundle: String?
    package var appName: String?
    package var domain: String?
    package var pageTitle: String?
    package var pageURL: String?
    package var generation: Int
    package var effectiveTier: AgentTier
    package var configuredTier: AgentTier
    package var ruleSource: Configuration.Agent.RuleSource
    package var unconfirmed: Bool
    package var elements: [CLIPickElement]
    package var pinnedTarget: Bool
    package var previousAppName: String?
    package var scroll: CLIPickScrollHint?
    package var notices: [String]
    /// True when only macOS window-frame buttons (close/minimize/zoom) are visible and page content is not exposed yet.
    package var contentPending: Bool
    /// What the reader could not see or had to guess (frames skipped, a tree trimmed, a menu read instead of the
    /// window), in words. Not page content.
    package var readNotes: [String] = []
    /// Boxes other than the page with more content (web); empty when none or not known.
    package var scrollAreas: [CLIPickScrollArea] = []

    package init(source: String, appBundle: String?, appName: String?, domain: String?, pageTitle: String?, pageURL: String?,
                 generation: Int, effectiveTier: AgentTier, configuredTier: AgentTier, ruleSource: Configuration.Agent.RuleSource,
                 unconfirmed: Bool, elements: [CLIPickElement], pinnedTarget: Bool = false, previousAppName: String? = nil,
                 scroll: CLIPickScrollHint? = nil, notices: [String] = [], contentPending: Bool = false) {
        self.source = source
        self.appBundle = appBundle
        self.appName = appName
        self.domain = domain
        self.pageTitle = pageTitle
        self.pageURL = pageURL
        self.generation = generation
        self.effectiveTier = effectiveTier
        self.configuredTier = configuredTier
        self.ruleSource = ruleSource
        self.unconfirmed = unconfirmed
        self.elements = elements
        self.pinnedTarget = pinnedTarget
        self.previousAppName = previousAppName
        self.scroll = scroll
        self.notices = notices
        self.contentPending = contentPending
    }
}

package struct CLIPickTextLine: Equatable {
    package var kind: String     // "heading" | "item" | "row" | "field" | "alert" | "text"
    package var text: String
    package var inPanel: Bool
    /// The scroll area whose hidden part holds this line (its id), and the way to scroll it into view.
    package var area: String?
    package var areaDirection: String?

    package init(kind: String, text: String, inPanel: Bool = false, area: String? = nil, areaDirection: String? = nil) {
        self.kind = kind
        self.text = text
        self.inPanel = inPanel
        self.area = area
        self.areaDirection = areaDirection
    }
}

package struct CLIPickReadResult: Equatable {
    package var source: String   // "app" | "web"
    package var appBundle: String?
    package var appName: String?
    package var domain: String?
    package var pageTitle: String?
    package var pageURL: String?
    package var pinnedTarget: Bool
    package var lines: [CLIPickTextLine]
    package var panelLines: Int
    package var scroll: CLIPickScrollHint?
    /// As `CLIPickSnapshot.readNotes`.
    package var readNotes: [String] = []
    /// As `CLIPickSnapshot.scrollAreas`.
    package var scrollAreas: [CLIPickScrollArea] = []

    package init(source: String, appBundle: String?, appName: String?, domain: String?, pageTitle: String?, pageURL: String?,
                 pinnedTarget: Bool = false, lines: [CLIPickTextLine], panelLines: Int = 0, scroll: CLIPickScrollHint? = nil) {
        self.source = source
        self.appBundle = appBundle
        self.appName = appName
        self.domain = domain
        self.pageTitle = pageTitle
        self.pageURL = pageURL
        self.pinnedTarget = pinnedTarget
        self.lines = lines
        self.panelLines = panelLines
        self.scroll = scroll
    }
}

package struct CLIPickAppRef: Equatable {
    package var pid: Int32
    package var name: String
    package var bundle: String?
    package var isWebBridge: Bool

    package init(pid: Int32, name: String, bundle: String?, isWebBridge: Bool = false) {
        self.pid = pid
        self.name = name
        self.bundle = bundle
        self.isWebBridge = isWebBridge
    }
}

/// What binding a target did to its accessibility tree (an Electron / Chromium app has to switch it on once).
package enum CLIPickPrepared: String, Equatable {
    /// A native app: nothing to switch on.
    case notNeeded
    /// Switched on earlier.
    case alreadyDone
    /// Switched on now.
    case switched
    /// Asked, and the app did not accept it: reads may miss parts of it.
    case refused
}

package struct CLIPickTargetInfo: Equatable {
    package var pinned: CLIPickAppRef?
    package var frontmost: CLIPickAppRef?
    package var previous: CLIPickAppRef?
    package var running: [CLIPickAppRef]
    /// Set when this call bound an app and asked its accessibility tree to be switched on.
    package var prepared: CLIPickPrepared?

    package init(pinned: CLIPickAppRef?, frontmost: CLIPickAppRef?, previous: CLIPickAppRef?, running: [CLIPickAppRef] = [],
                 prepared: CLIPickPrepared? = nil) {
        self.pinned = pinned
        self.frontmost = frontmost
        self.previous = previous
        self.running = running
        self.prepared = prepared
    }
}

package struct CLIPickActRequest: Equatable {
    package var ids: [String]
    package var action: String
    package var text: String?
    package var useFocusedInput: Bool
    package var why: String?
    package var agent: String?
    package var noRefresh: Bool
    package var app: String?

    package init(ids: [String], action: String, text: String? = nil, useFocusedInput: Bool = false, why: String? = nil,
                 agent: String? = nil, noRefresh: Bool = false, app: String? = nil) {
        self.ids = ids
        self.action = action
        self.text = text
        self.useFocusedInput = useFocusedInput
        self.why = why
        self.agent = agent
        self.noRefresh = noRefresh
        self.app = app
    }
}

package struct CLIPickScrollRequest: Equatable {
    package var direction: String // one of `PickRegistry.scrollDirections`
    package var pages: Int        // 1...`PickRegistry.maxScrollPages`
    package var why: String?
    package var agent: String?
    package var app: String?
    /// `--in <id>`: a scroll area's id, or an element's id meaning the nearest box around it that scrolls. Nil: the
    /// page (or the box around the selection), as before.
    package var within: String?

    package init(direction: String, pages: Int = 1, why: String? = nil, agent: String? = nil, app: String? = nil, within: String? = nil) {
        self.direction = direction
        self.pages = pages
        self.why = why
        self.agent = agent
        self.app = app
        self.within = within
    }
}

/// A step that names no element: keys or text for whatever has the keyboard in the target app, or text for the
/// clipboard. Announced and decided on the controller like an element action or a scroll.
package enum CLIPickInput: Equatable {
    /// Key combinations sent in order, each as key codes (`KeyNames`): `[[55, 0], [55, 8]]` is `cmd+a`, `cmd+c`.
    case keys([[Int]])
    /// One line of text typed as real key events, with no ⌘A before it and no element needed.
    case type(String)
    /// Text put on the clipboard in place of what the person had there.
    case clipboard(String)

    /// The word the commands, the call record and `--json` use for it.
    package var word: String {
        switch self {
        case .keys: return "keys"
        case .type: return "type"
        case .clipboard: return "clipboard"
        }
    }

    /// The combinations as they are written (`cmd+a`); empty for the other kinds.
    package var combos: [String] {
        guard case .keys(let combos) = self else { return [] }
        return combos.map { $0.map(KeyNames.name).joined(separator: "+") }
    }

    /// One of the combinations is copy or cut (`cmd+c`, `cmd+x`): the clipboard then holds what was selected.
    package var copies: Bool {
        guard case .keys(let combos) = self else { return false }
        return combos.contains { Set($0) == [55, 8] || Set($0) == [55, 7] }
    }

    /// Every combination only selects, copies or moves the view (`PickRegistry.readOnlyShortcuts`): the step changes
    /// nothing in the target, so it is never asked about. Typed text and clipboard text always change something.
    package var readOnly: Bool {
        guard case .keys(let combos) = self, !combos.isEmpty else { return false }
        let sides: [Int: Int] = [54: 55, 60: 56, 61: 58, 62: 59]
        return combos.allSatisfy { combo in
            let held = Set(combo.filter(PickRegistry.modifierKeys.contains).map { sides[$0] ?? $0 })
            let plain = combo.filter { !PickRegistry.modifierKeys.contains($0) }
            return plain.count == 1 && PickRegistry.readOnlyShortcuts.contains { $0.key == plain[0] && $0.modifiers == held }
        }
    }

    /// The text typed or put on the clipboard; nil for keys.
    package var text: String? {
        switch self {
        case .keys: return nil
        case .type(let text), .clipboard(let text): return text
        }
    }
}

package struct CLIPickInputRequest: Equatable {
    package var input: CLIPickInput
    package var why: String?
    package var agent: String?
    package var noRefresh: Bool
    package var app: String?

    package init(input: CLIPickInput, why: String? = nil, agent: String? = nil, noRefresh: Bool = false, app: String? = nil) {
        self.input = input
        self.why = why
        self.agent = agent
        self.noRefresh = noRefresh
        self.app = app
    }
}

/// What the clipboard holds, for `dsctl pick clipboard`. Text only: a picture or another kind is named, not read.
package struct CLIPickClipboard: Equatable {
    /// The text, cut to `PickRegistry.maxClipboardChars`; nil when the clipboard holds no text.
    package var text: String?
    /// How long the whole text is (before the cut).
    package var chars: Int
    /// A password manager marked it as a secret: the text is not given.
    package var concealed: Bool
    /// Files on the clipboard, as paths.
    package var files: [String]
    /// What else is there when there is no text (`image`, `other`).
    package var kinds: [String]

    package var truncated: Bool { (text?.count ?? 0) < chars }

    package init(text: String?, chars: Int = 0, concealed: Bool = false, files: [String] = [], kinds: [String] = []) {
        self.text = text
        self.chars = max(chars, text?.count ?? 0)
        self.concealed = concealed
        self.files = files
        self.kinds = kinds
    }
}

/// One element that is still there after an action but reads differently. `before` / `after` are raw values; nil when
/// there was none (no state, an empty value, no name).
package struct CLIPickElementChange: Equatable {
    package enum Field: String { case state, value, label }
    package var id: String
    package var kind: String
    package var label: String
    package var field: Field
    package var before: String?
    package var after: String?
    package var directTarget: Bool

    package init(id: String, kind: String, label: String, field: Field, before: String?, after: String?, directTarget: Bool = false) {
        self.id = id
        self.kind = kind
        self.label = label
        self.field = field
        self.before = before
        self.after = after
        self.directTarget = directTarget
    }
}

/// Compact post-action delta between the pre-action snapshot and the fresh post-action snapshot (`PickDeltaDomain`).
package struct CLIPickDelta: Equatable {
    package var generation: Int
    package var pageChanged: Bool
    package var appName: String?
    package var domain: String?
    package var pageTitle: String?
    package var focus: CLIPickElement?
    package var added: [CLIPickElement]
    package var addedTotal: Int
    package var removed: [CLIPickElement]
    package var removedCount: Int
    package var changed: [CLIPickElementChange]
    package var notices: [String]
    package var targetAlreadySelected: Bool
    package var snapshot: CLIPickSnapshot?
    /// The read after the action failed: nothing below is known, and this says why.
    package var readBackFailure: String? = nil

    /// No read-back after the action (the read failed): says so instead of answering as if nothing changed.
    package static func notReadBack(_ reason: String) -> CLIPickDelta {
        var delta = CLIPickDelta(generation: 0, pageChanged: false)
        delta.readBackFailure = reason
        return delta
    }

    package init(generation: Int, pageChanged: Bool, appName: String? = nil, domain: String? = nil, pageTitle: String? = nil,
                 focus: CLIPickElement? = nil, added: [CLIPickElement] = [], addedTotal: Int = 0, removed: [CLIPickElement] = [],
                 removedCount: Int = 0, changed: [CLIPickElementChange] = [], notices: [String] = [],
                 targetAlreadySelected: Bool = false, snapshot: CLIPickSnapshot? = nil) {
        self.generation = generation
        self.pageChanged = pageChanged
        self.appName = appName
        self.domain = domain
        self.pageTitle = pageTitle
        self.focus = focus
        self.added = added
        self.addedTotal = addedTotal
        self.removed = removed
        self.removedCount = removedCount
        self.changed = changed
        self.notices = notices
        self.targetAlreadySelected = targetAlreadySelected
        self.snapshot = snapshot
    }

    package static func compute(before: CLIPickSnapshot, after: CLIPickSnapshot, actedElement: CLIPickElement? = nil) -> CLIPickDelta {
        PickDeltaDomain.compute(before: before, after: after, actedElement: actedElement)
    }
}

package enum CLIPickRunStepKind: Equatable {
    case act(ids: [String], action: String, text: String?)
    case focusedInput(action: String, text: String)
    case scroll(direction: String, pages: Int, within: String? = nil)
    case input(CLIPickInput)
    case find(kind: String, label: String, action: String, text: String?, position: String? = nil, state: String? = nil)
    case wait(kind: String, label: String, timeout: Double, position: String? = nil, state: String? = nil)
    // `dsctl go` (GO-3): targets are resolved when the line runs (an index against the generation the Agent last
    // read, a name against the screen as it is then).
    /// `T`, `p m o + - f i`: an action on one element.
    case target(GoTarget, action: String, text: String?)
    /// `w T [SEC]`.
    case waitFor(GoTarget, timeout: Double)
    /// `s [dir] [N] [in T]`.
    case scrollIn(direction: String, pages: Int, within: GoTarget?)
    /// `z MS`.
    case pause(milliseconds: Int)
    /// `d SRC DST|+DX,DY [speed]` (GO-6): press on the source's centre, move there at the speed, let go.
    case drag(GoTarget, to: GoDragEnd, speed: GoDragSpeed)
    /// `?`: what changed so far goes into the reply.
    case look
    /// `stop [TEXT]`: the program ends here, as a success.
    case stop(String?)
    /// `fail TEXT`: the program ends here, as a failure.
    case fail(String)
    /// A line that cannot run (written wrong, or a verb a later card brings): the run stops on it.
    case refuse(code: String, reason: String, hint: String?)
    // The small state machine (GO-4): the structures as jumps over the steps.
    // Step numbers here are 0-based places in the run's steps. None of them is an action: no tier, no feel of its own.
    /// `if COND`: when the condition does not hold, go on at `otherwise` (the `else` part, or past the block).
    case branch(GoCondition, otherwise: Int)
    /// `else`: the end of the `if` part, past the block.
    case jump(to: Int)
    /// `repeat N` / `until COND [N]`: one more round, or on at `exit`.
    case loop(CLIGoLoop, exit: Int)
    /// A loop's `end`: back to its head.
    case loopEnd(head: Int)
    /// A rule's `end`: back to the step the rule fired before.
    case ruleEnd

    /// Changes nothing on screen: no reaction time, never asks the person, no wait for the screen to settle.
    package var readOnly: Bool {
        switch self {
        case .scroll, .scrollIn, .wait, .waitFor, .pause, .look, .stop, .fail, .refuse: return true
        case .branch, .jump, .loop, .loopEnd, .ruleEnd: return true
        case .act, .focusedInput, .input, .find, .target, .drag: return false
        }
    }

    /// A structure of the small state machine, not a line that does something.
    package var isControl: Bool {
        switch self {
        case .branch, .jump, .loop, .loopEnd, .ruleEnd: return true
        default: return false
        }
    }
}

package struct CLIPickRunStep: Equatable {
    package var index: Int          // 1-indexed step number
    package var raw: String         // original trimmed line
    package var kind: CLIPickRunStepKind
    package var why: String?
    /// `dsctl go`: the line in the text (blank and comment lines counted); `index` for `pick run`.
    package var line: Int
    /// `dsctl go` `~`: a failure is noted and the run goes on.
    package var optional: Bool

    package init(index: Int, raw: String, kind: CLIPickRunStepKind, why: String? = nil, line: Int? = nil, optional: Bool = false) {
        self.index = index
        self.raw = raw
        self.kind = kind
        self.why = why
        self.line = line ?? index
        self.optional = optional
    }
}

package struct CLIPickRunRequest: Equatable {
    package var steps: [CLIPickRunStep]
    package var why: String?
    package var stepDelay: Double?
    package var noRefresh: Bool
    package var agent: String?
    package var app: String?
    /// `dsctl go`: line by line, as far as it gets (nil: `pick run`, all lines checked before the first runs).
    package var go: CLIGoPlan?

    package init(steps: [CLIPickRunStep], why: String? = nil, stepDelay: Double? = nil, noRefresh: Bool = false,
                 agent: String? = nil, app: String? = nil, go: CLIGoPlan? = nil) {
        self.steps = steps
        self.why = why
        self.stepDelay = stepDelay
        self.noRefresh = noRefresh
        self.agent = agent
        self.app = app
        self.go = go
    }
}

package struct CLIPickRunStepResult: Equatable {
    package var step: Int
    package var raw: String
    package var tier: AgentTier
    package var action: String
    package var element: CLIPickElement?

    package init(step: Int, raw: String, tier: AgentTier, action: String, element: CLIPickElement? = nil) {
        self.step = step
        self.raw = raw
        self.tier = tier
        self.action = action
        self.element = element
    }
}

package struct CLIPickRunFailure: Equatable {
    package var step: Int
    package var raw: String
    package var code: String
    package var reason: String
    package var otherElement: CLIPickElement?
    package var candidates: [CLIPickElement]
    /// The next step when the failure has its own (a line written wrong); nil: the code's usual hint.
    package var hint: String?

    package init(step: Int, raw: String, code: String, reason: String, otherElement: CLIPickElement? = nil, candidates: [CLIPickElement] = [],
                 hint: String? = nil) {
        self.step = step
        self.raw = raw
        self.code = code
        self.reason = reason
        self.otherElement = otherElement
        self.candidates = candidates
        self.hint = hint
    }
}

package struct CLIPickRunReport: Equatable {
    package var totalSteps: Int
    package var completed: [CLIPickRunStepResult]
    package var failure: CLIPickRunFailure?
    package var remaining: [String]
    package var delta: CLIPickDelta?
    /// `dsctl go`: the program's lines and what happened to each (nil: `pick run`).
    package var go: CLIGoDetail?

    package init(totalSteps: Int, completed: [CLIPickRunStepResult], failure: CLIPickRunFailure? = nil, remaining: [String] = [], delta: CLIPickDelta? = nil,
                 go: CLIGoDetail? = nil) {
        self.totalSteps = totalSteps
        self.completed = completed
        self.failure = failure
        self.remaining = remaining
        self.delta = delta
        self.go = go
    }
}

package enum CLIPickOutcome: Equatable {
    case acted(tier: AgentTier, element: CLIPickElement, action: String, text: String? = nil, fallback: Bool, fallbackReason: String? = nil, focused: Bool, delta: CLIPickDelta? = nil)
    case scrolled(tier: AgentTier, direction: String, pages: Int, dx: Double, dy: Double, atEdge: Bool, snapshot: CLIPickSnapshot?)
    /// Keys, typed text or clipboard text went out (`CLIPickInput`). `sent`: how many of the key combinations were
    /// sent before a stop (all of them when nothing stopped it; 1 for text).
    case sent(tier: AgentTier, input: CLIPickInput, sent: Int, delta: CLIPickDelta? = nil)
    case ran(CLIPickRunReport)
    /// A scroll that was performed (in whole or in part) but whose reply cannot be the plain `.scrolled`: stopped part
    /// way, not read back, or not measured. Never "No action taken" for pages that were scrolled.
    case scrolledInterrupted(CLIPickScrollReport)
    /// `reason` is the whole first line when `otherElement` is set (the person chose something else); otherwise the
    /// describer puts it after "No action taken:".
    case refused(code: String, reason: String, otherElement: CLIPickElement?, delta: CLIPickDelta? = nil)
}

package struct CLIAgentStatusSnapshot: Equatable {
    package var configured: Configuration.Agent
    package var confirmed: Configuration.Agent
    package var looser: [Configuration.Agent.LooserChange]
    package var frontBundle: String?
    package var frontName: String?
    package var frontDomain: String?
    package var frontEffective: AgentTier
    package var frontSource: Configuration.Agent.RuleSource
    package var confirmedKnown: Bool
    package var frontPickable: Bool
    /// Why the front page's domain is unknown (the page did not answer), said as it is.
    package var frontNote: String? = nil

    package init(configured: Configuration.Agent, confirmed: Configuration.Agent, looser: [Configuration.Agent.LooserChange],
                 frontBundle: String?, frontName: String?, frontDomain: String?, frontEffective: AgentTier,
                 frontSource: Configuration.Agent.RuleSource, confirmedKnown: Bool = true, frontPickable: Bool = true) {
        self.configured = configured
        self.confirmed = confirmed
        self.looser = looser
        self.frontBundle = frontBundle
        self.frontName = frontName
        self.frontDomain = frontDomain
        self.frontEffective = frontEffective
        self.frontSource = frontSource
        self.confirmedKnown = confirmedKnown
        self.frontPickable = frontPickable
    }
}

package struct CLIPickListError: Error, Equatable, Sendable {
    package var code: String
    package var reason: String

    package init(code: String, reason: String) {
        self.code = code
        self.reason = reason
    }
}

/// What really happened in a scroll that was stopped, not read back, or not measured (`.scrolledInterrupted`).
package struct CLIPickScrollReport: Equatable {
    package var tier: AgentTier
    package var direction: String
    package var pagesAsked: Int
    /// Pages whose steps were all sent before the scroll ended.
    package var pagesDone: Int
    /// The movement measured; nil when it was not measured (said so in the reply).
    package var dx: Double?
    package var dy: Double?
    /// Why it stopped before all pages, in words (takeover, the person acting, a failed step); nil: it did not stop.
    package var stoppedBy: String?
    /// Stable code for the stop (`TAKEOVER`, `CONTROLLER_STILL`, a step's error code); nil: it did not stop.
    package var stopCode: String?
    /// Why the read after the scroll failed; nil when it was read back (or not attempted because it stopped).
    package var readBackFailure: String?
    package var snapshot: CLIPickSnapshot?

    package init(tier: AgentTier, direction: String, pagesAsked: Int, pagesDone: Int, dx: Double?, dy: Double?,
                 stoppedBy: String? = nil, stopCode: String? = nil, readBackFailure: String? = nil,
                 snapshot: CLIPickSnapshot? = nil) {
        self.tier = tier; self.direction = direction; self.pagesAsked = pagesAsked; self.pagesDone = pagesDone
        self.dx = dx; self.dy = dy; self.stoppedBy = stoppedBy; self.stopCode = stopCode
        self.readBackFailure = readBackFailure; self.snapshot = snapshot
    }
}
