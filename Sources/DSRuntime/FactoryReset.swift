import DSConfig
import Foundation

/// AC-SAFE (design 7): 恢复出厂设置. Only 设置 › 通用 › 恢复出厂设置 starts it, and only a physical confirmation on the
/// controller (PICK-GUARD) lets it run: the page, `dsctl` and the tool service can ask for it but never say yes. This
/// file has no timing, gesture or anti-forgery of its own — the confirmation service owns all of that, and its proof is
/// redeemed here for this subject before anything is touched.
///
/// Once confirmed: a backup of everything (`SetupImporter.makeBackup`, the whole `assets/` folder too; nothing goes on
/// if it fails) → the shipped configuration committed through the store's transaction (actor `factory`) → `assets/`
/// removed → `factory-reset-done`. `local.json` (cards, memos, microphone, handoff) is never touched.
///
/// The way back is **that backup** (「备份与恢复」, which restores `assets/` too), not 回退: the history keeps the version
/// before, but once `assets/` is gone a version naming an asset is refused (`safety.assets`); the store then points the
/// refusal at the backup.
package final class FactoryReset {
    package static let subject = "factory-reset"
    package static let prompt = "factoryReset.confirm.prompt"
    /// Seconds to hold and to wait; the service clamps both (1…10, 5…60).
    package static let hold = 5.0, timeout = 30.0
    /// `factory-reset-done` waits for the confirmation's own `confirm-done` to finish.
    package static let doneCueDelay = 0.3

    package struct Environment {
        package var confirm: () -> PhysicalConfirm
        package var backup: () throws -> String
        package var reset: (String, @escaping (Result<Configuration, Error>) -> Void) -> Void
        package var removeAssets: () throws -> Void
        package var emit: (ConfigCue) -> Void
        package var after: (Double, @escaping () -> Void) -> Void
        package var now: () -> Date
        package var log: (String) -> Void
        package init(confirm: @escaping () -> PhysicalConfirm, backup: @escaping () throws -> String,
                     reset: @escaping (String, @escaping (Result<Configuration, Error>) -> Void) -> Void, removeAssets: @escaping () throws -> Void,
                     emit: @escaping (ConfigCue) -> Void, after: @escaping (Double, @escaping () -> Void) -> Void, now: @escaping () -> Date,
                     log: @escaping (String) -> Void) {
            self.confirm = confirm; self.backup = backup; self.reset = reset; self.removeAssets = removeAssets
            self.emit = emit; self.after = after; self.now = now; self.log = log
        }
    }
    /// How the last one ended: `done`, `cancelled`, `untrusted`, `unavailable`, `failed` (with `message`). For
    /// `untrusted` the failed check is `reason`, with its `detail` and `subject`, which the page names.
    package struct Last: Equatable {
        package var outcome: String
        package var reason: String?
        package var detail: String? = nil, subject: String? = nil
        package var at: Date
        package var backup: String?
        package var message: String?
        package var json: [String: Any] {
            var result: [String: Any] = ["outcome": outcome, "at": ISO8601DateFormatter().string(from: at)]
            if let reason { result["reason"] = reason }
            if let detail { result["detail"] = detail }
            if let subject { result["subject"] = subject }
            if let backup { result["backup"] = backup }
            if let message { result["message"] = message }
            return result
        }
    }

    package var environment: Environment
    package private(set) var running = false
    package private(set) var last: Last?
    package init(environment: Environment) { self.environment = environment }

    /// Asks the controller for the confirmation. False when one is already running or the confirmation cannot start
    /// (`last` says why).
    @discardableResult package func start() -> Bool {
        precondition(AppEngine.loop.isOnEngine)
        guard !running else { return false }
        running = true
        let confirm = environment.confirm()
        let started = confirm.request(.init(prompt: Self.prompt, subject: Self.subject, hold: Self.hold, timeout: Self.timeout)) {
            [weak self] outcome in self?.confirmed(outcome, by: confirm)
        }
        return started != nil
    }

    private func confirmed(_ outcome: PhysicalConfirm.Outcome, by confirm: PhysicalConfirm) {
        guard case .confirmed(let proof) = outcome else {
            finish(outcome.kind, reason: outcome.reason, detail: outcome.detail, subject: outcome.subject); return
        }
        guard confirm.redeem(proof, subject: Self.subject) else { finish("untrusted", reason: "redeem"); return }
        let backup: String
        do { backup = try environment.backup() } catch {
            finish("failed", message: L10n.t("app.factoryReset.backupFailed.error", ["error": String(describing: error)])); return
        }
        environment.log("恢复出厂设置：已备份 \(backup)")
        environment.reset(backup) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                finish("failed", backup: backup, message: Configuration.fieldErrors(error).first?["message"]
                       ?? L10n.t("app.factoryReset.failed.error"))
            case .success:
                do { try environment.removeAssets() } catch {
                    finish("failed", backup: backup, message: L10n.t("app.factoryReset.assetsFailed.error")); return
                }
                environment.after(Self.doneCueDelay) { [environment] in environment.emit(.factoryResetDone) }
                environment.log("恢复出厂设置：完成")
                finish("done", backup: backup)
            }
        }
    }
    private func finish(_ outcome: String, reason: String? = nil, detail: String? = nil, subject: String? = nil,
                        backup: String? = nil, message: String? = nil) {
        running = false
        last = Last(outcome: outcome, reason: reason, detail: detail, subject: subject, at: environment.now(), backup: backup, message: message)
    }

    /// What the page polls (`factoryResetState`): whether one runs, how the last ended, and why it cannot start now.
    package var state: [String: Any] {
        var result: [String: Any] = ["running": running, "last": last?.json ?? NSNull()]
        result["unavailable"] = running ? NSNull() : (environment.confirm().unavailable?.rawValue ?? NSNull())
        return result
    }
}

extension FactoryReset.Environment {
    /// The App's: the shared confirmation, the store's backups and transaction, the `assets/` beside `config.json`.
    package static func live(store: ConfigurationStore, runtime: ConnectionRuntime, importer: @escaping () -> SetupImporter?) -> Self {
        let assets = URL(fileURLWithPath: store.path).deletingLastPathComponent().appendingPathComponent("assets")
        return .init(confirm: { PhysicalConfirm.shared }, backup: {
                        // No importer (the page went away): no backup, so nothing is reset.
                        guard let importer = importer() else { throw CocoaError(.fileWriteUnknown) }
                        return try importer.makeBackup()
                     },
                     reset: { backup, done in store.factoryReset(runtime: runtime, backup: backup, completion: done) },
                     removeAssets: { if FileManager.default.fileExists(atPath: assets.path) { try FileManager.default.removeItem(at: assets) } },
                     emit: { $0.emit() }, after: { _ = AppEngine.loop.schedule(after: $0, $1) },
                     now: { AppEngine.clock.wallNow }, log: { print($0) })
    }
}
