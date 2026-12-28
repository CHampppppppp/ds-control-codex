import Foundation

/// `dsctl go` as the App runs it (GO-3): the program's lines go to the App as
/// `CLIPickRunStep`s (`CLIGo.steps`), with this plan beside them so the reply can count every written line.
package struct CLIGoPlan: Equatable {
    /// The written lines (not blank, not comments) by their number in the text, in order, the `why` line included.
    package var writtenLines: [Int]

    /// GO-4: the `on` rules, each with where its body starts in the run's steps.
    package var rules: [CLIGoRule]
    /// GO-4: the steps of the program itself; the rules' bodies follow them (nil: every step).
    package var mainSteps: Int?
    /// GO-4: the program has a structure (`if`, a loop, a rule): the reply carries the trace line.
    package var structured: Bool

    package init(writtenLines: [Int], rules: [CLIGoRule] = [], mainSteps: Int? = nil, structured: Bool = false) {
        self.writtenLines = writtenLines
        self.rules = rules
        self.mainSteps = mainSteps
        self.structured = structured
    }

    /// Lines written in the whole text.
    package var total: Int { writtenLines.count }
}

/// GO-4: a loop head (§五): `repeat N`, or `until COND` at most `rounds` times.
package enum CLIGoLoop: Equatable {
    case times(Int)
    case until(GoCondition, rounds: Int)

    package var rounds: Int {
        switch self {
        case .times(let n), .until(_, let n): return n
        }
    }
}

/// GO-4: an `on COND` rule: before every line of the program, while the condition holds, its body runs first.
package struct CLIGoRule: Equatable {
    /// The `on` line in the text, and as written.
    package var line: Int
    package var raw: String
    package var condition: GoCondition
    /// Where the body starts in the run's steps (0-based); it ends with a `ruleEnd` step.
    package var start: Int

    package init(line: Int, raw: String, condition: GoCondition, start: Int) {
        self.line = line
        self.raw = raw
        self.condition = condition
        self.start = start
    }
}

/// GO-4: how a program with structures went (§五, the trace line):
/// `go 37 actions · until ×12 · on "允许通知" ×2 · ended: …`.
package struct CLIGoTrace: Equatable {
    /// Actions performed, loops and rules included (at most `GoRegistry.maxActions`).
    package var actions: Int
    /// Every loop that was entered, in written order, with the rounds it began (over every entry).
    package var loops: [CLIGoLoopTrace]
    /// Every rule, in written order, with how often it fired.
    package var rules: [CLIGoRuleTrace]
    /// When the run ended inside a rule's body: the program's own line the rule fired before (where to go on).
    package var resumeLine: Int?

    package init(actions: Int = 0, loops: [CLIGoLoopTrace] = [], rules: [CLIGoRuleTrace] = [], resumeLine: Int? = nil) {
        self.actions = actions
        self.loops = loops
        self.rules = rules
        self.resumeLine = resumeLine
    }
}

package struct CLIGoLoopTrace: Equatable {
    package var line: Int
    /// `repeat` or `until`.
    package var word: String
    package var rounds: Int
    /// `until`: its condition held (the loop ended by it).
    package var met: Bool

    package init(line: Int, word: String, rounds: Int = 0, met: Bool = false) {
        self.line = line
        self.word = word
        self.rounds = rounds
        self.met = met
    }
}

package struct CLIGoRuleTrace: Equatable {
    package var line: Int
    /// The `on` line as written (`on "允许通知"`).
    package var raw: String
    package var fires: Int

    package init(line: Int, raw: String, fires: Int = 0) {
        self.line = line
        self.raw = raw
        self.fires = fires
    }
}

/// What happened to a `dsctl go` program's lines.
package struct CLIGoDetail: Equatable {
    /// The lines that ran, in order.
    package var done: [Int]
    /// `~` lines that failed and were passed over.
    package var skipped: [CLIGoSkip]
    /// `?` lines: what had changed on screen when each was reached.
    package var looks: [CLIGoLook]
    /// The `stop` line the program ended on, and its text.
    package var stoppedByProgram: Int?
    package var stopText: String?
    /// GO-4: how a program with structures went (nil: no structure, no trace line).
    package var trace: CLIGoTrace?

    package init(done: [Int] = [], skipped: [CLIGoSkip] = [], looks: [CLIGoLook] = [], stoppedByProgram: Int? = nil,
                 stopText: String? = nil, trace: CLIGoTrace? = nil) {
        self.done = done
        self.skipped = skipped
        self.looks = looks
        self.stoppedByProgram = stoppedByProgram
        self.stopText = stopText
        self.trace = trace
    }
}

/// A `~` line that failed.
package struct CLIGoSkip: Equatable {
    package var line: Int
    package var raw: String
    package var code: String
    package var reason: String

    package init(line: Int, raw: String, code: String, reason: String) {
        self.line = line
        self.raw = raw
        self.code = code
        self.reason = reason
    }
}

/// A `?` line: the changes since the run began (nil delta: the screen could not be read there, `failure` says why).
package struct CLIGoLook: Equatable {
    package var line: Int
    package var delta: CLIPickDelta?
    package var failure: String?

    package init(line: Int, delta: CLIPickDelta?, failure: String? = nil) {
        self.line = line
        self.delta = delta
        self.failure = failure
    }
}

/// The status line every `dsctl pick` and `dsctl go` reply ends with (§三 `@`): a monotonic time, the front window,
/// the focus and what is held down. It also carries the screen lock, which refuses every call while it lasts.
package struct CLIPickState: Equatable {
    /// Seconds on a monotonic clock (the system's uptime): later replies always say more.
    package var time: Double
    package var app: String?
    package var window: String?
    /// The focused element's id in the last read, when it is known.
    package var focus: String?
    /// Keys and mouse buttons held down now (`cmd`, `shift`, `mouse-left` …); empty: none.
    package var held: [String]
    /// The screen is locked, asleep, or another user's session is in front: every call is refused `SCREEN_LOCKED`.
    package var locked: Bool
    /// The screen was locked since the Agent's last call and is open again: said once, so the Agent reads again.
    package var unlockedSinceLastCall: Bool

    package init(time: Double, app: String? = nil, window: String? = nil, focus: String? = nil, held: [String] = [],
                 locked: Bool = false, unlockedSinceLastCall: Bool = false) {
        self.time = time
        self.app = app
        self.window = window
        self.focus = focus
        self.held = held
        self.locked = locked
        self.unlockedSinceLastCall = unlockedSinceLastCall
    }
}
