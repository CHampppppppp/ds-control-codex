import Foundation

/// CFG-CORE: the settings that used to live in UserDefaults move once into `config.json` and `local.json`.
///
/// Runs at startup before the store is made. Each value that is valid and differs from the default is written; an
/// invalid one is skipped. On success UserDefaults records `configurationMigration = 1` and this never runs again. When
/// the configuration file was broken at startup (the app fell back to the built-in one) nothing is written or recorded,
/// so the broken file is never overwritten and the move is tried again next launch. The old keys stay (an older
/// version still reads them); `handoffPassphrase` is never touched.
enum SettingsMigration {
    static let flag = "configurationMigration"

    /// UserDefaults key → how it changes the configuration (false when the stored value is not valid).
    static let configured: [(key: String, apply: (inout Configuration, Any) -> Bool)] = [
        ("hapticFeel", { c, value in
            guard let feel = value as? String, VoiceCoilHaptics.feels.contains(feel) else { return false }
            c.haptics.feel = feel; return true
        }),
        ("hapticStrength", { c, value in
            guard let number = value as? NSNumber, VoiceCoilHaptics.strengths.contains(number.doubleValue) else { return false }
            c.haptics.strength = number.doubleValue; return true
        }),
        ("controllerAppearance", { c, value in
            guard let fields = PageBridge.appearance(value) else { return false }
            c.appearance.shell = fields["shell"] as! String; c.appearance.follow = fields["follow"] as! Bool; return true
        }),
        ("micLockEnabled", { c, value in
            guard let on = value as? Bool else { return false }
            c.dictation.micLock = on; return true
        }),
        ("memoFeedbackRepository", { c, value in
            guard let on = value as? Bool else { return false }
            c.dictation.memoFeedback = on; return true
        }),
    ]
    /// UserDefaults keys that go to `local.json` (`LocalStore.places`), with their check.
    static let localKeys: [(key: String, valid: (Any) -> Bool)] = [
        ("memoFolder", { ($0 as? String).map { $0.hasPrefix("/") && $0.utf8.count <= 1024 } ?? false }),
        ("memoRepositories", { ($0 as? Data).flatMap { try? JSONDecoder().decode([MemoRepository].self, from: $0) }.map { $0.count <= 64 } ?? false }),
        ("micLockFallback", { ($0 as? String).map { $0.utf8.count <= 256 } ?? false }),
        ("handoffEdge", { ($0 as? String).flatMap(Handoff.Edge.init(rawValue:)) != nil }),
        ("handoffHost", { ($0 as? String).map { $0.utf8.count <= 253 } ?? false }),
    ]

    struct Outcome { var configuration: Configuration; var moved: [String]; var skipped: [String]; var done: Bool }

    /// - Parameters:
    ///   - write: saves the migrated configuration (the store's own atomic write); throws to leave the flag unset.
    ///   - fileSound: false when the configuration file was broken at startup.
    static func run(_ configuration: Configuration, defaults: UserDefaults, local: LocalStore, fileSound: Bool,
                    write: (Configuration) throws -> Void) -> Outcome {
        var outcome = Outcome(configuration: configuration, moved: [], skipped: [], done: false)
        guard defaults.integer(forKey: flag) != 1, fileSound else { return outcome }
        var next = configuration
        for (key, apply) in configured {
            guard let value = defaults.object(forKey: key) else { continue }
            var trial = next
            if apply(&trial, value), (try? Configuration.validated(trial.encoded(differencesOnly: true))) != nil {
                next = trial; outcome.moved.append(key)
            } else { outcome.skipped.append(key) }
        }
        do {
            if next != configuration { try write(next) }
        } catch { return outcome }
        for (key, valid) in localKeys {
            guard let value = defaults.object(forKey: key) else { continue }
            if valid(value) { local.set(value, forKey: key); outcome.moved.append(key) } else { outcome.skipped.append(key) }
        }
        defaults.set(1, forKey: flag)
        outcome.configuration = next
        outcome.done = true
        return outcome
    }
}
