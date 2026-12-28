import Foundation

/// Registry for `dsctl go`, the short form of `pick`.
///
/// The one place the words of a `go` program are listed: verbs, block words, condition words, drag speeds, the
/// nine-cell positions and the limits a parser can check. Every word is ASCII, so a program never needs a word in
/// another script on the command line; only element names (in quotes) and the text to enter may be in any language.
package enum GoRegistry {
    // MARK: Verbs

    /// Verb → the `pick` action it stands for (an element action: target, then text for `f` / `i`).
    package static let elementVerbs: [String: String] = [
        "p": "press", "m": "menu", "o": "new-tab", "+": "increment", "-": "decrement", "f": "fill", "i": "insert",
    ]
    /// Every verb, in the order the help and the "which verbs" hint list them.
    package static let verbs: [String] = ["p", "m", "o", "+", "-", "f", "i", "t", "k", "c", "d", "s", "w", "z", "?", "why"]
    /// The block words (`if` … `else` … `end`, loops, rules, early ends).
    package static let blockWords: [String] = ["if", "else", "end", "repeat", "until", "on", "stop", "fail"]
    /// A line starting with this may fail without stopping the program.
    package static let optionalMark: Character = "~"
    /// `s` direction: one letter (or the full word `pick scroll` takes) → the `pick scroll` direction.
    package static let scrollDirections: [String: String] = [
        "d": "down", "u": "up", "l": "left", "r": "right", "down": "down", "up": "up", "left": "left", "right": "right",
    ]
    /// `s … in T`: the word before the scroll area.
    package static let scrollAreaWord = "in"
    /// `@tl` … `@br` → the `pick` position (nine cells of the window).
    package static let positions: [String: String] = [
        "tl": "top-left", "t": "top", "tr": "top-right", "l": "left", "c": "center", "r": "right",
        "bl": "bottom-left", "b": "bottom", "br": "bottom-right",
    ]
    /// The position cells in reading order, for the hint.
    package static let positionCells: [String] = ["tl", "t", "tr", "l", "c", "r", "bl", "b", "br"]

    // MARK: Conditions

    /// `app NAME`: the app in front.
    package static let appWord = "app"
    /// `page TEXT`: the web page's title or address contains the text.
    package static let pageWord = "page"
    /// `!"name"`: the element is not on screen.
    package static let notMark: Character = "!"

    // MARK: Limits a parser can check

    /// Written lines (not blank, not comments).
    package static let maxLines = 48
    /// `repeat N` and `until COND N`.
    package static let maxRounds = 50
    /// `until COND` without a number.
    package static let defaultUntilRounds = 20
    /// `on COND` rules in one program.
    package static let maxRules = 4
    /// `z MS`.
    package static let maxPauseMS = 2000
    /// `d SRC +DX,DY`: each of DX and DY at most this many points either way.
    package static let maxDragOffset = 10000
    /// A name in quotes.
    package static let maxNameChars = 200
    /// `app NAME`, `page TEXT`, `stop TEXT`, `fail TEXT`.
    package static let maxConditionChars = 200

    // MARK: The run (GO-3)

    /// After a line that changes something, the run waits for the first accessibility change, at most this long.
    package static let settleSeconds = 0.3
    /// Lines in a `?` look's changes and in the closing `Δ`; more are counted, not listed.
    package static let maxDeltaLines = 12
    /// A line the run cannot do yet (a structure or verb a later card brings).
    package static let notYetCode = "UNSUPPORTED"

    // MARK: Limits the run checks (GO-4)

    /// Actions one program may perform, loops and rules included.
    package static let maxActions = 128
    /// One program's longest run.
    package static let maxRunSeconds = 300.0
    /// How often one rule may fire.
    package static let maxRuleFires = 5

    // MARK: Shapes

    /// How each verb and block word is written, for the "write it like this" hint. Grammar, not prose: placeholders
    /// are the ASCII ones of the design (T target, TEXT to the end of the line, N number).
    package static let shapes: [String: String] = [
        "p": "p T", "m": "m T", "o": "o T", "+": "+ T", "-": "- T", "f": "f T TEXT", "i": "i T TEXT", "t": "t TEXT",
        "k": "k COMBO…", "c": "c TEXT", "d": "d SRC DST|+DX,DY [deliberate|balanced|fast]", "s": "s [u|d|l|r] [N] [in T]",
        "w": "w T [SEC]", "z": "z MS", "?": "?", "why": "why TEXT",
        "if": "if COND", "else": "else", "end": "end", "repeat": "repeat N", "until": "until COND [N]", "on": "on COND",
        "stop": "stop [TEXT]", "fail": "fail TEXT",
        "target": "7 · 3:7 · \"name\" · button \"name\" @tr",
        "cond": "\"name\" · !\"name\" · 7 checked · app NAME · page TEXT",
    ]

    /// A list as the hints show it.
    package static func listed(_ words: [String]) -> String { words.joined(separator: " · ") }
}

/// `d` speed: points per second, and the shortest and longest drag (§一 拖拽). There is no instant speed.
package enum GoDragSpeed: String, CaseIterable, Equatable {
    case deliberate, balanced, fast

    package static let standard: GoDragSpeed = .balanced

    package var pointsPerSecond: Double {
        switch self {
        case .deliberate: return 500
        case .balanced: return 1000
        case .fast: return 2000
        }
    }

    package var shortestSeconds: Double {
        switch self {
        case .deliberate: return 0.8
        case .balanced: return 0.5
        case .fast: return 0.3
        }
    }

    package static let longestSeconds = 3.0

    /// Distance ÷ speed, clamped to the shortest and longest drag.
    package func seconds(distance: Double) -> Double {
        min(Self.longestSeconds, max(shortestSeconds, abs(distance) / pointsPerSecond))
    }
}
