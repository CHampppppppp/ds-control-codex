import Foundation

/// The Mac's virtual key codes by name (ANSI layout), so a macro or a shortcut can be written `cmd+shift+[` instead of
/// `[55,56,33]`, and the catalog and `describe` can say which key a code is. Names are lowercase; a few have aliases.
/// These are key names, not translated text (like `Tab` and `Escape` in the catalog).
package enum KeyNames {
    package static let byCode: [Int: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e",
        15: "r", 16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
        28: "8", 29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 36: "return", 37: "l", 38: "j", 39: "'",
        40: "k", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".", 48: "tab", 49: "space", 50: "`",
        51: "delete", 53: "escape", 54: "rightcmd", 55: "cmd", 56: "shift", 57: "capslock", 58: "option", 59: "ctrl",
        60: "rightshift", 61: "rightoption", 62: "rightctrl", 63: "fn", 64: "f17", 65: "keypad.", 67: "keypad*",
        69: "keypad+", 71: "keypadclear", 72: "volumeup", 73: "volumedown", 74: "mute", 75: "keypad/", 76: "keypadenter",
        78: "keypad-", 79: "f18", 80: "f19", 81: "keypad=", 82: "keypad0", 83: "keypad1", 84: "keypad2", 85: "keypad3",
        86: "keypad4", 87: "keypad5", 88: "keypad6", 89: "keypad7", 90: "f20", 91: "keypad8", 92: "keypad9", 96: "f5",
        97: "f6", 98: "f7", 99: "f3", 100: "f8", 101: "f9", 103: "f11", 105: "f13", 106: "f16", 107: "f14", 109: "f10",
        111: "f12", 113: "f15", 114: "help", 115: "home", 116: "pageup", 117: "forwarddelete", 118: "f4", 119: "end",
        120: "f2", 121: "pagedown", 122: "f1", 123: "left", 124: "right", 125: "down", 126: "up",
    ]
    static let aliases: [String: Int] = [
        "command": 55, "⌘": 55, "alt": 58, "opt": 58, "⌥": 58, "control": 59, "⌃": 59, "⇧": 56, "enter": 36, "esc": 53,
        "+": 24, "backspace": 51, "del": 117, "plus": 24, "minus": 27, "comma": 43, "period": 47, "slash": 44, "backslash": 42,
        "semicolon": 41, "quote": 39, "grave": 50, "leftbracket": 33, "rightbracket": 30, "equal": 24,
        "arrowleft": 123, "arrowright": 124, "arrowdown": 125, "arrowup": 126,
        // Sky Dive's names, which models already write.
        "right_cmd": 54, "right_command": 54, "right_shift": 60, "right_option": 61, "right_alt": 61, "right_ctrl": 62,
        "right_control": 62, "left_bracket": 33, "right_bracket": 30, "apostrophe": 39, "page_up": 116, "page_down": 121,
    ]
    static let byName: [String: Int] = Dictionary(byCode.map { ($1, $0) }, uniquingKeysWith: { a, _ in a }).merging(aliases) { a, _ in a }

    package static func name(_ code: Int) -> String { byCode[code] ?? String(code) }
    /// `cmd + c` for `[55, 8]`.
    package static func names(_ codes: [Int]) -> String { codes.map(name).joined(separator: " + ") }

    /// `cmd+shift+[` (or `cmd + c`, or a list of names and numbers) → key codes; nil names the first token not known.
    package struct Unknown: Error { package var token: String }
    package static func codes(_ value: Any) -> Result<[Int], Unknown> {
        var tokens: [Any]
        if let text = value as? String {
            // `+` alone (or at the end) is the key itself, not a separator.
            var parts: [String] = [], current = ""
            for ch in text.replacingOccurrences(of: " ", with: "") {
                if ch == "+", !current.isEmpty { parts.append(current); current = "" } else { current.append(ch) }
            }
            if !current.isEmpty { parts.append(current) }
            tokens = parts
        } else if let list = value as? [Any] { tokens = list } else { return .failure(Unknown(token: String(describing: value))) }
        var out: [Int] = []
        for token in tokens {
            if let number = token as? Int { out.append(number); continue }
            guard let text = token as? String else { return .failure(Unknown(token: String(describing: token))) }
            if let code = byName[text.lowercased()] { out.append(code) } else if let code = Int(text) { out.append(code) } else { return .failure(Unknown(token: text)) }
        }
        return out.isEmpty ? .failure(Unknown(token: "")) : .success(out)
    }
}
