// AC-CORE: the configuration lives in the `DSConfig` library (model, validation, defaults, catalog, plan / commit,
// history). Re-exported here once, so every file of the App reads `Configuration` exactly as before, without an import.
import Foundation
@_exported import DSConfig
// XP-106: the same for the runtime's library and the platform interfaces, so `AppEngine`, `ConnectionScheduler` and
// `Cancellation` read in every file of the App as the names they replaced did.
@_exported import DSRuntime
@_exported import DSApp
@_exported import DSProtocol
@_exported import PAL
import DSBase

/// By name, not the whole module: DSBase has a `SHA256` beside CryptoKit's.
typealias ConfigurationFileSystem = DSBase.ConfigurationFileSystem

/// Tests and old callers hand `UserDefaults` where the settings are read by key.
extension UserDefaults: SettingsDefaults {}

extension ConfigurationStore {
    /// This build's name, for `writtenBy`.
    static let appBuild: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["DSControlBuild"] as? String ?? info["CFBundleShortVersionString"] as? String ?? "dev"   // l10n: data (a build name)
    }()
}
