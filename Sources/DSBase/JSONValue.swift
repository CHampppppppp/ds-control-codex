// Strict JSON in plain Swift (XP-103): the value, the reader and the one byte form.
//
// The reader takes RFC 8259 and nothing else, keeps a number as it was spelled, and refuses an object that names a
// member twice. The canonical form is what a configuration's version is the hash of, so it is written here, by rules
// that do not depend on the system's own JSON code: the same value gives the same bytes on macOS and on Windows.
// Nothing in this file imports anything. What needs Foundation's values is in JSONFoundation.swift.

/// A JSON value as it was written. A number keeps its spelling, so reading loses and rounds nothing.
package indirect enum JSONValue: Equatable, Sendable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(String), bool(Bool), null

    package var text: String? { if case .string(let s) = self { return s }; return nil }
    package var fields: [String: JSONValue]? { if case .object(let f) = self { return f }; return nil }
    package var items: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    package var flag: Bool? { if case .bool(let b) = self { return b }; return nil }
}

// MARK: - Reading

extension JSONValue {
    /// Why a text is not JSON, and where. `path` names the value being read: `$`, `$.name`, `$.list[2]`.
    package struct SyntaxError: Error, Equatable, Sendable, CustomStringConvertible {
        package enum Kind: String, Sendable {
            /// The bytes are not UTF-8.
            case utf8
            /// Something other than white space follows the value.
            case trailing
            /// Nested deeper than the reader was told to go.
            case depth
            /// The text ends where a value should be.
            case cut
            /// Not the start of any value.
            case value
            /// An object's member has to start with a string.
            case stringExpected
            /// A string with a bad escape, half a surrogate pair or a bare control character.
            case string
            /// The text ends inside a string.
            case stringCut
            /// The object already has a member of this name.
            case duplicate
            case colon, comma
            /// A minus sign with nothing after it.
            case number
            /// A decimal point with no digit after it.
            case fraction
            /// An exponent with no digit in it.
            case exponent
        }
        package let kind: Kind
        package let path: String
        /// The byte the reader had reached.
        package let offset: Int
        package var description: String { "JSON \(kind.rawValue) at \(path) (byte \(offset))" }
    }

    /// How deep the reader goes unless told otherwise: the outermost value is level 0.
    package static let usualDepth = 16

    /// The value `bytes` spell, or the first thing wrong with them.
    package static func parse(_ bytes: some Sequence<UInt8>, depth: Int = usualDepth) throws -> JSONValue {
        var reader = Reader(bytes: Array(bytes), limit: depth)
        if let bad = firstByteNotUTF8(reader.bytes) { throw SyntaxError(kind: .utf8, path: "$", offset: bad) }
        let value = try reader.value(0, path: "$")
        reader.space()
        guard reader.i == reader.bytes.count else { throw reader.error(.trailing, "$") }
        return value
    }
    package static func parse(_ text: String, depth: Int = usualDepth) throws -> JSONValue { try parse(Array(text.utf8), depth: depth) }

    /// Where `bytes` stop being well-formed UTF-8 (Unicode table 3-7: no overlong forms, no surrogates, nothing past
    /// U+10FFFF), nil when they are well-formed throughout.
    package static func firstByteNotUTF8(_ bytes: [UInt8]) -> Int? {
        var i = 0
        let count = bytes.count
        while i < count {
            let lead = bytes[i]
            if lead < 0x80 { i += 1; continue }
            let more: Int, second: ClosedRange<UInt8>
            switch lead {
            case 0xc2...0xdf: more = 1; second = 0x80...0xbf
            case 0xe0: more = 2; second = 0xa0...0xbf
            case 0xed: more = 2; second = 0x80...0x9f
            case 0xe1...0xef: more = 2; second = 0x80...0xbf
            case 0xf0: more = 3; second = 0x90...0xbf
            case 0xf1...0xf3: more = 3; second = 0x80...0xbf
            case 0xf4: more = 3; second = 0x80...0x8f
            default: return i
            }
            guard i + more < count, second.contains(bytes[i + 1]) else { return i }
            if more >= 2 { for k in 2...more where !(0x80...0xbf).contains(bytes[i + k]) { return i } }
            i += more + 1
        }
        return nil
    }

    private struct Reader {
        let bytes: [UInt8]
        let limit: Int
        var i = 0

        func error(_ kind: SyntaxError.Kind, _ path: String) -> SyntaxError { SyntaxError(kind: kind, path: path, offset: i) }

        mutating func space() { while i < bytes.count, bytes[i] == 32 || bytes[i] == 10 || bytes[i] == 13 || bytes[i] == 9 { i += 1 } }
        mutating func take(_ byte: UInt8) -> Bool {
            space()
            if i < bytes.count, bytes[i] == byte { i += 1; return true }
            return false
        }

        mutating func value(_ depth: Int, path: String) throws -> JSONValue {
            space()
            guard depth <= limit else { throw error(.depth, path) }
            guard i < bytes.count else { throw error(.cut, path) }
            if take(123) {
                var fields: [String: JSONValue] = [:]
                if take(125) { return .object(fields) }
                while true {
                    let key = try string(path)
                    guard fields[key] == nil else { throw error(.duplicate, path + "." + key) }
                    guard take(58) else { throw error(.colon, path) }
                    fields[key] = try value(depth + 1, path: path + "." + key)
                    if take(125) { return .object(fields) }
                    guard take(44) else { throw error(.comma, path) }
                }
            }
            if take(91) {
                var items: [JSONValue] = []
                if take(93) { return .array(items) }
                while true {
                    items.append(try value(depth + 1, path: path + "[\(items.count)]"))
                    if take(93) { return .array(items) }
                    guard take(44) else { throw error(.comma, path) }
                }
            }
            if bytes[i] == 34 { return .string(try string(path)) }
            for (word, literal) in [("true", JSONValue.bool(true)), ("false", .bool(false)), ("null", .null)] where bytes[i...].starts(with: word.utf8) {
                i += word.utf8.count
                return literal
            }
            return .number(try number(path))
        }

        /// A number, as spelled: an optional minus, an integer with no leading zero, an optional fraction and exponent.
        mutating func number(_ path: String) throws -> String {
            func digit(_ at: Int) -> Bool { at < bytes.count && bytes[at] >= 48 && bytes[at] <= 57 }
            let start = i
            if bytes[i] == 45 { i += 1 }
            guard i < bytes.count else { throw error(.number, path) }
            if bytes[i] == 48 { i += 1 } else {
                guard bytes[i] >= 49, bytes[i] <= 57 else { throw error(.value, path) }
                while digit(i) { i += 1 }
            }
            if i < bytes.count, bytes[i] == 46 {
                i += 1
                guard digit(i) else { throw error(.fraction, path) }
                while digit(i) { i += 1 }
            }
            if i < bytes.count, bytes[i] == 69 || bytes[i] == 101 {
                i += 1
                if i < bytes.count, bytes[i] == 43 || bytes[i] == 45 { i += 1 }
                guard digit(i) else { throw error(.exponent, path) }
                while digit(i) { i += 1 }
            }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        /// A string. First find where it ends (a backslash carries the byte after it), then read what is inside.
        mutating func string(_ path: String) throws -> String {
            space()
            guard i < bytes.count, bytes[i] == 34 else { throw error(.stringExpected, path) }
            i += 1
            let first = i
            while i < bytes.count {
                let byte = bytes[i]
                i += 1
                if byte == 92 {
                    guard i < bytes.count else { break }
                    i += 1
                } else if byte == 34 {
                    guard let text = Self.unescaped(bytes[first..<(i - 1)]) else { throw error(.string, path) }
                    return text
                }
            }
            throw error(.stringCut, path)
        }

        /// The text between the quotes, or nil when it has an escape JSON does not have, half a surrogate pair, or a
        /// control character written bare.
        static func unescaped(_ inside: ArraySlice<UInt8>) -> String? {
            var out = [UInt8]()
            out.reserveCapacity(inside.count)
            var j = inside.startIndex
            let end = inside.endIndex
            func hex4(_ at: Int) -> UInt32? {
                guard at + 4 <= end else { return nil }
                var value: UInt32 = 0
                for k in at..<(at + 4) {
                    let c = inside[k]
                    switch c {
                    case 48...57: value = value << 4 | UInt32(c - 48)
                    case 65...70: value = value << 4 | UInt32(c - 55)
                    case 97...102: value = value << 4 | UInt32(c - 87)
                    default: return nil
                    }
                }
                return value
            }
            while j < end {
                let byte = inside[j]
                if byte < 0x20 { return nil }
                guard byte == 92 else { out.append(byte); j += 1; continue }
                guard j + 1 < end else { return nil }
                let escape = inside[j + 1]
                j += 2
                switch escape {
                case 34, 92, 47: out.append(escape)
                case 98: out.append(8)
                case 102: out.append(12)
                case 110: out.append(10)
                case 114: out.append(13)
                case 116: out.append(9)
                case 117:
                    guard var scalar = hex4(j) else { return nil }
                    j += 4
                    if (0xd800...0xdbff).contains(scalar) {
                        guard j + 2 <= end, inside[j] == 92, inside[j + 1] == 117, let low = hex4(j + 2), (0xdc00...0xdfff).contains(low) else { return nil }
                        scalar = 0x10000 + ((scalar - 0xd800) << 10) + (low - 0xdc00)
                        j += 6
                    } else if (0xdc00...0xdfff).contains(scalar) {
                        return nil
                    }
                    guard let character = Unicode.Scalar(scalar) else { return nil }
                    Unicode.UTF8.encode(character) { out.append($0) }
                default: return nil
                }
            }
            return String(decoding: out, as: UTF8.self)
        }
    }
}

// MARK: - The one byte form

extension JSONValue {
    /// One byte form for this value, so the same configuration always hashes the same — in any process, on any run,
    /// on any system, whatever order a dictionary came out in. Members sorted by the UTF-8 bytes of their names, no
    /// white space, a whole number written as an integer and any other number in Swift's shortest round-trip form,
    /// strings escaped only where JSON requires.
    package var canonical: String {
        var out = ""
        write(into: &out)
        return out
    }
    /// The SHA-256 of the canonical form, in hexadecimal.
    package var canonicalHash: String { SHA256.hex(canonical.utf8) }

    private func write(into out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let flag): out += flag ? "true" : "false"
        case .string(let text): Self.writeCanonical(string: text, into: &out)
        case .number(let spelling): out += Double(spelling).map(Self.canonical(number:)) ?? "null"
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                item.write(into: &out)
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (index, name) in fields.keys.sorted(by: Self.bytesFirst).enumerated() {
                if index > 0 { out += "," }
                Self.writeCanonical(string: name, into: &out)
                out += ":"
                fields[name]!.write(into: &out)
            }
            out += "}"
        }
    }

    /// The order members are written in: by the UTF-8 bytes of their names.
    package static func bytesFirst(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    /// A number in the canonical form: a whole number below 10^15 as an integer (so 2.0 and 2 are the same, and minus
    /// zero is 0), anything else as Swift prints a Double, and `null` for what JSON cannot say (infinity, not a number).
    package static func canonical(number: Double) -> String {
        guard number.isFinite else { return "null" }
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return "\(number)"
    }

    /// A string in the canonical form: the quote, the backslash and the control characters escaped, all else as it is.
    package static func writeCanonical(string: String, into out: inout String) {
        out += "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    let digits = Array("0123456789abcdef".unicodeScalars)
                    out += "\\u00"
                    out.unicodeScalars.append(digits[Int(scalar.value >> 4)])
                    out.unicodeScalars.append(digits[Int(scalar.value & 15)])
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}
