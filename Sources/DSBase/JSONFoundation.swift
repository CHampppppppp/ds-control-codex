// Strict JSON for the values Foundation hands out (XP-103): telling a boolean from a number, and the canonical form
// of a tree as JSONSerialization reads it or as Swift code builds it.

import Foundation

extension NSNumber {
    /// Whether this is a JSON `true` or `false` and not a 1 or a 0.
    ///
    /// JSONSerialization reads both as an NSNumber, and `as? Bool` takes a 1 for `true`. On macOS the two differ in
    /// their CoreFoundation type; Foundation elsewhere has no call for that, so this asks what holds on both: the
    /// same class and the same encoding as a boolean made here, and equal to one of the two.
    package var isJSONBoolean: Bool {
        let yes = JSONBooleans.yes
        return type(of: self) == type(of: yes) && String(cString: objCType) == JSONBooleans.encoding
            && (self == yes || self == JSONBooleans.no)
    }
}

private enum JSONBooleans {
    static let yes = NSNumber(value: true)
    static let no = NSNumber(value: false)
    static let encoding = String(cString: yes.objCType)
}

extension JSONValue {
    /// The canonical form (see `canonical`) of a tree of Foundation's values: dictionaries, arrays, strings, numbers,
    /// booleans, NSNull and nil — what JSONSerialization reads, and what a `[String: Any]` built in Swift holds.
    package static func canonical(_ value: Any?) -> String {
        var out = ""
        write(value, into: &out)
        return out
    }
    /// The SHA-256 of that canonical form, in hexadecimal.
    package static func canonicalHash(_ value: Any?) -> String { SHA256.hex(canonical(value).utf8) }

    private static func write(_ value: Any?, into out: inout String) {
        switch value {
        case nil, is NSNull: out += "null"
        case let text as String: writeCanonical(string: text, into: &out)
        case let object as [String: Any]:
            out += "{"
            for (index, name) in object.keys.sorted(by: bytesFirst).enumerated() {
                if index > 0 { out += "," }
                writeCanonical(string: name, into: &out)
                out += ":"
                write(object[name]!, into: &out)
            }
            out += "}"
        case let list as [Any]:
            out += "["
            for (index, item) in list.enumerated() {
                if index > 0 { out += "," }
                write(item, into: &out)
            }
            out += "]"
        case let number as NSNumber:
            out += number.isJSONBoolean ? (number.boolValue ? "true" : "false") : canonical(number: number.doubleValue)
        default: writeCanonical(string: String(describing: value!), into: &out)
        }
    }
}
