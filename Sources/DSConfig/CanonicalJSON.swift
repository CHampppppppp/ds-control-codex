import DSBase
import Foundation

/// AC-CORE: one byte form for a JSON value, so the same configuration always hashes the same — in any process, on any
/// run, whatever order a dictionary came out in. Keys sorted by their UTF-8 bytes, no whitespace, a whole number written
/// as an integer and any other number in Swift's shortest round-trip form, strings escaped only where JSON requires.
///
/// XP-103: the form and the hash are DSBase's (`JSONValue.canonical`, `SHA256`), the same bytes on every system; the
/// rules are the ones this file held before, moved there unchanged.
package enum CanonicalJSON {
    package static func encode(_ value: Any?) -> String { JSONValue.canonical(value) }

    package static func sha256(_ text: String) -> String { SHA256.hex(text.utf8) }

    /// The hash of a value's canonical form.
    package static func hash(_ value: Any?) -> String { sha256(encode(value)) }
}

extension Configuration {
    /// AC-CORE: what `config.json` holds for this configuration — the differences from the built-in defaults, without
    /// what belongs in `local.json`. Versions are taken of this, so a local card never changes the version.
    package var fileObject: [String: Any] {
        var root = object(differencesOnly: true)
        for key in Self.localKeys { root[key] = nil }
        return root
    }
    /// The version of a configuration: the SHA-256 of its `fileObject` in canonical form.
    package var version: String { CanonicalJSON.hash(fileObject) }
}
