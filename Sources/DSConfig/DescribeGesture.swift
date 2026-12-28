import Foundation

/// AC-CLI: the page's gesture sentences (`ui/src/core/combos.ts · gestureSentence`, `comboLabel`, `inputName`) in Swift,
/// so `dsctl describe` says a combo the way its card does. Both sides run the cases in
/// `Tests/Fixtures/gesture-sentences.json`; change one side and that file, and the other side's test fails until it
/// says the same.
package enum DescribeGesture {
    /// combos.ts · `Combo`: the key as written (no canonical reordering: the sentence follows the key).
    package struct Combo: Equatable {
        package var gesture: String
        package var prefix: [String]
        package var inputs: [String]
        package var seconds: Double?
    }

    static var names: [String: String] {
        var names = PadKeys.symbols   // KEY-ICONS: the one key table
        for id in ["leftStickUp", "leftStickDown", "leftStickLeft", "leftStickRight", "rightStickUp", "rightStickDown", "rightStickLeft",
                   "rightStickRight", "touchpad", "touchpadLeft", "touchpadRight", "touchpadQ1", "touchpadQ2", "touchpadQ3", "touchpadQ4",
                   "l2Full", "r2Full", "lsUp", "lsDown", "lsLeft", "lsRight", "rsUp", "rsDown", "rsLeft", "rsRight"] {
            names[id] = L10n.t("combo.input.\(id).name")
        }
        return names
    }
    static func direction(_ name: String) -> String? {
        ["Up": "up", "Down": "down", "Left": "left", "Right": "right"][name].map { L10n.t("direction.\($0).name") }
    }

    package static func isStickEdge(_ id: String) -> Bool { id.range(of: "^[lr]s(Up|Down|Left|Right)$", options: .regularExpression) != nil }
    package static func inputName(_ id: String) -> String { names[id] ?? id }

    package static func parse(_ key: String) -> Combo {
        let colon = key.firstIndex(of: ":")
        let gesture = colon.map { String(key[..<$0]) } ?? key
        let rest = colon.map { String(key[key.index(after: $0)...]) } ?? ""
        func split(_ text: String, _ separator: Character) -> [String] { text.split(separator: separator, omittingEmptySubsequences: false).map(String.init) }
        if gesture == "hold", rest.contains("@") {
            let halves = split(rest, "@")
            return Combo(gesture: gesture, prefix: [], inputs: split(halves[0], "+"), seconds: Double(halves[1]))
        }
        guard gesture == "seq" else { return Combo(gesture: gesture, prefix: [], inputs: split(rest, "+"), seconds: nil) }
        let halves = split(rest, ">")
        return Combo(gesture: gesture, prefix: split(halves[0], "+"), inputs: split(halves.count > 1 ? halves[1] : "", ","), seconds: nil)
    }

    static func tenths(_ seconds: Double) -> String { String(format: "%.1f", seconds) }

    /// combos.ts · `comboLabel`.
    package static func label(_ key: String) -> String {
        let combo = parse(key), shown = combo.inputs.map(inputName)
        switch combo.gesture {
        case "seq": return L10n.t("combo.seq.status", ["prefix": combo.prefix.map(inputName).joined(separator: "+"), "keys": shown.joined(separator: " ")])
        case "chord": return shown.joined(separator: " + ")
        case "hold":
            if let seconds = combo.seconds { return L10n.t("combo.holdSeconds.status", ["keys": shown.joined(separator: "+"), "seconds": tenths(seconds)]) }
            return L10n.t("combo.long.status", ["key": shown.first ?? ""])
        case "double": return L10n.t("combo.double.status", ["key": shown.first ?? ""])
        default: return shown.first ?? ""
        }
    }

    /// combos.ts · `gestureSentence`: one bound gesture as a sentence, without its time.
    package static func sentence(_ key: String) -> String {
        let combo = parse(key)
        if combo.gesture != "hold" || combo.seconds == nil && combo.inputs.count == 1 && !isStickEdge(combo.inputs[0]) {
            return combo.gesture == "hold" ? L10n.t("combo.hold.status", ["input": inputName(combo.inputs[0])]) : label(key)
        }
        let sticks = combo.inputs.filter(isStickEdge), rest = combo.inputs.filter { !isStickEdge($0) }
        var both: String?
        if sticks.count == 2, sticks[0].dropFirst(2) == sticks[1].dropFirst(2), let direction = direction(String(sticks[0].dropFirst(2))) {
            both = L10n.t("combo.bothSticks.status", ["direction": direction])
        }
        let parts = rest.map(inputName) + (both.map { [$0] } ?? sticks.map(inputName))
        return rest.isEmpty ? parts.joined(separator: L10n.t("list.comma.label")) : L10n.t("combo.holdAll.status", ["inputs": parts.joined(separator: " + ")])
    }

    /// The sentence with its time, the way `describe` says a gesture: 「两个摇杆都向下推到底 1.0 秒」.
    package static func timed(_ key: String) -> String {
        let combo = parse(key)
        guard combo.gesture == "hold", let seconds = combo.seconds else { return sentence(key) }
        return L10n.t("app.tool.describe.held.status", ["gesture": sentence(key), "seconds": tenths(seconds)])
    }
}
