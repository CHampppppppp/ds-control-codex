import DSBase
import Foundation

/// XP-103: reading JSON whose numbers are kept, as Foundation values.
///
/// Where the code reads JSON back and the numbers go on into a configuration, a version or a comparison, it reads
/// through DSBase's strict reader, not JSONSerialization: on Windows JSONSerialization reads a number written with
/// more than about 17 characters a few last bits off (the theme's geometry has such numbers), on macOS one with more
/// than about 18. The strict reader gives the nearest Double on both systems.
/// What comes out has the shapes JSONSerialization gives: `[String: Any]`, `[Any]`, `String`, `NSNumber` (an integer
/// spelling as an integer, a boolean as a boolean), `NSNull`.
///
/// Where it differs from JSONSerialization: a member named twice, half a surrogate pair and a bare control character in
/// a string are refused (JSONSerialization may take them); it goes 64 levels deep.
package enum StrictRead {
    package static func value(_ data: Data) -> Any? {
        guard let value = try? JSONValue.parse(Array(data), depth: 64) else { return nil }
        return foundation(value)
    }
    package static func object(_ data: Data) -> [String: Any]? { value(data) as? [String: Any] }

    package static func foundation(_ value: JSONValue) -> Any {
        switch value {
        case .object(let fields): return fields.mapValues(foundation)
        case .array(let items): return items.map(foundation)
        case .string(let text): return text
        case .bool(let flag): return NSNumber(value: flag)
        case .null: return NSNull()
        case .number(let spelling):
            if !spelling.contains(where: { $0 == "." || $0 == "e" || $0 == "E" }), let whole = Int(spelling) { return NSNumber(value: whole) }
            return NSNumber(value: Double(spelling) ?? .nan)
        }
    }
}
