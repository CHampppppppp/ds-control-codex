import Foundation

/// A parsed `dsctl go` program: what the run (GO-3) executes.
///
/// Parsing never refuses the whole text. It keeps every statement it could read before the first wrong line, and that
/// line's error. The run performs `statements`, then stops with `failure` (when there is one), so the reply reads
/// "done up to line N − 1, line N is wrong".
package struct GoProgram: Equatable {
    /// Top-level statements in written order, blocks holding their bodies. A block that the wrong line falls in, or
    /// that is never closed, is left out whole: no loop or condition runs with half its body.
    package var statements: [GoStatement]
    /// Written lines (not blank, not comments) in the whole text, including any after the failure.
    package var lineCount: Int
    /// The first wrong line, or nil when the whole text parsed.
    package var failure: GoFailure?

    package init(statements: [GoStatement] = [], lineCount: Int = 0, failure: GoFailure? = nil) {
        self.statements = statements
        self.lineCount = lineCount
        self.failure = failure
    }

    /// The `on` rules, in written order.
    package var rules: [GoStatement] { statements.filter { if case .rule = $0.kind { return true } else { return false } } }
}

/// The line a program could not be read past.
package struct GoFailure: Equatable, Error {
    /// 1-based line in the text (blank and comment lines counted); 0 when the text has no written line.
    package var line: Int
    /// The line as written, trimmed.
    package var raw: String
    /// ASCII refusal code (`USAGE`, `BAD_VERB`, `UNCLOSED_BLOCK`, …).
    package var code: String
    /// The word the error is about, when there is one.
    package var subject: String?
    /// Why, then the next step.
    package var reason: String
    package var hint: String

    package init(line: Int, raw: String, code: String, subject: String? = nil, reason: String, hint: String) {
        self.line = line
        self.raw = raw
        self.code = code
        self.subject = subject
        self.reason = reason
        self.hint = hint
    }
}

/// One written line, with what it does.
package struct GoStatement: Equatable {
    /// 1-based line in the text.
    package var line: Int
    /// The line as written, trimmed (with its `~`).
    package var raw: String
    /// `~`: a failure is noted and the program goes on.
    package var optional: Bool
    /// The text of the last `why` line written above it, blocks or not (needed by the `guide` tier).
    package var why: String?
    package var kind: GoStatementKind

    package init(line: Int, raw: String, optional: Bool = false, why: String? = nil, kind: GoStatementKind) {
        self.line = line
        self.raw = raw
        self.optional = optional
        self.why = why
        self.kind = kind
    }
}

package indirect enum GoStatementKind: Equatable {
    case action(GoAction)
    /// `if COND` … [`else` …] `end`.
    case ifBlock(GoCondition, then: [GoStatement], otherwise: [GoStatement]?, elseLine: Int?, endLine: Int)
    /// `repeat N` … `end`.
    case repeatBlock(rounds: Int, body: [GoStatement], endLine: Int)
    /// `until COND [N]` … `end`: rounds until the condition holds, at most `rounds`.
    case untilBlock(GoCondition, rounds: Int, body: [GoStatement], endLine: Int)
    /// `on COND` … `end`: before every step, while the condition holds, run the body first.
    case rule(GoCondition, body: [GoStatement], endLine: Int)
    /// `stop [TEXT]`: end here, as a success.
    case stop(String?)
    /// `fail TEXT`: end here, as a failure.
    case fail(String)
}

/// What one action line does. Element actions keep `pick`'s action words (`press`, `fill`, …).
package enum GoAction: Equatable {
    /// `T`, `p m o + - f i`: an action on one element; `text` for `fill` / `insert`.
    case element(GoTarget, action: String, text: String?)
    /// `t`, `k`, `c`: keys, typed text or the clipboard, with no element.
    case input(CLIPickInput)
    /// `d SRC DST|+DX,DY [speed]`.
    case drag(GoTarget, to: GoDragEnd, speed: GoDragSpeed)
    /// `s [dir] [N] [in T]`.
    case scroll(direction: String, pages: Int, within: GoTarget?)
    /// `w T [SEC]`: wait for it to appear.
    case wait(GoTarget, timeout: Double)
    /// `z MS`.
    case pause(milliseconds: Int)
    /// `?`: look here, put what changed in the reply.
    case look

    /// Changes nothing on screen (no reaction time, never asks the person): `s`, `w`, `z`, `?`.
    package var readOnly: Bool {
        switch self {
        case .scroll, .wait, .pause, .look: return true
        case .element, .input, .drag: return false
        }
    }
}

/// Where a drag ends.
package enum GoDragEnd: Equatable {
    case target(GoTarget)
    /// Points from the source's centre.
    case offset(dx: Int, dy: Int)
}

/// An element, as a `go` line names it.
package enum GoTarget: Equatable {
    /// `7`: index 7 of the generation the Agent last read.
    case index(Int)
    /// `3:7`: a full element id.
    case element(String)
    /// `"保存"`, `button "保存" @tr`.
    case name(GoName)

    /// The full element id, given the generation last read; nil for a name.
    package func elementID(lastGeneration: Int) -> String? {
        switch self {
        case .index(let i): return "\(lastGeneration):\(i)"
        case .element(let id): return id
        case .name: return nil
        }
    }
}

/// An element by name: exactly one on screen must match.
package struct GoName: Equatable {
    /// `PickRegistry.kinds`, or nil for any kind.
    package var kind: String?
    package var label: String
    /// `PickRegistry.positions` (`top-right`, …), or nil for anywhere.
    package var position: String?

    package init(kind: String? = nil, label: String, position: String? = nil) {
        self.kind = kind
        self.label = label
        self.position = position
    }
}

/// What `if`, `until` and `on` test. Each is read straight off the element table: no variables, no values carried on.
package enum GoCondition: Equatable {
    /// `"name"`: on screen.
    case shown(GoName)
    /// `!"name"`: not on screen.
    case notShown(GoName)
    /// `7 checked`: the element is in this state (`PickRegistry.states`).
    case state(GoTarget, String)
    /// `app NAME`: this app is in front.
    case app(String)
    /// `page TEXT`: the page title or address contains the text.
    case page(String)
}
