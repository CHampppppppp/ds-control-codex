import DSBase
import DSConfig
import Foundation
import PAL

/// AC-SAFE (design 1): watches `config.json` for changes made outside the App (an editor, `cp`, a script) and has the
/// store read it again through every check (`ConfigurationStore.reloadFromFile`). A file that passes runs at once and is
/// recorded as actor `file`; one that does not is never applied — the configuration before it keeps running and the
/// reasons go to the diagnostics page.
///
/// - The events come from a `ConfigFileSource`: the system's own (macOS: ds-pad/ConfigWatcher.swift), or a look at the
///   file every so often (`PolledFileSource`).
/// - 500 ms after the last event; while the store is busy, or the file is half written (unreadable), up to three more
///   tries.
/// - The App's own writes come back as the version already running and do nothing.
/// - The same refused file (by content) cues once.
package final class ConfigWatcher {
    package static let debounce = 0.5, retries = 3

    package struct Environment {
        package var reload: (@escaping (ConfigurationStore.ReloadOutcome) -> Void) -> Void
        /// SHA-256 of the file as it is now, nil when it cannot be read.
        package var fileHash: () -> String?
        package var emit: (ConfigCue) -> Void
        package var after: (Double, @escaping () -> Void) -> Void
        package var log: (String) -> Void
        package init(reload: @escaping (@escaping (ConfigurationStore.ReloadOutcome) -> Void) -> Void, fileHash: @escaping () -> String?,
                     emit: @escaping (ConfigCue) -> Void, after: @escaping (Double, @escaping () -> Void) -> Void, log: @escaping (String) -> Void) {
            self.reload = reload; self.fileHash = fileHash; self.emit = emit; self.after = after; self.log = log
        }
    }

    package var environment: Environment
    private let path: String
    private var generation = 0, tries = 0
    private var reloading = false, again = false
    /// The content of the last refused file, so saving the same mistake again stays quiet.
    package private(set) var lastRefused: String?
    private let source: any ConfigFileSource
    private var started = false
    private var stopped = false

    package init(path: String, environment: Environment, source: any ConfigFileSource) { self.path = path; self.environment = environment; self.source = source }

    // ---- What a change does (tests drive this directly) ----

    /// Something changed: wait for the writes to settle, then read.
    package func changed() {
        precondition(AppEngine.loop.isOnEngine)
        guard !stopped else { return }
        generation += 1; tries = 0
        let token = generation
        environment.after(Self.debounce) { [weak self] in
            guard let self, self.generation == token else { return }
            self.check()
        }
    }
    private func check() {
        guard !stopped else { return }
        if reloading { again = true; return }
        reloading = true
        let token = generation
        environment.reload { [weak self] outcome in
            guard let self else { return }
            reloading = false
            if again { again = false; changed(); return }
            switch outcome {
            case .loaded:
                lastRefused = nil
                environment.log("配置：已载入 config.json 的改动")
                environment.emit(.fileLoaded)
            case .rejected:
                let hash = environment.fileHash()
                if hash == nil || hash != lastRefused { environment.emit(.fileRejected) }
                lastRefused = hash
                environment.log("配置：config.json 的改动没生效")
            case .unchanged:
                break
            case .busy, .unreadable:
                guard tries < Self.retries, generation == token else { return }
                tries += 1
                environment.after(Self.debounce) { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.check()
                }
            }
        }
    }

    // ---- The file system ----

    package func start() {
        precondition(AppEngine.loop.isOnEngine)
        guard !stopped, !started else { return }
        started = true
        // What each asset was when last committed, kept across launches (`asset.changed`).
        if AssetHashes.shared.file == nil {
            AssetHashes.shared = AssetHashes(file: URL(fileURLWithPath: Paths.parent(path)).appendingPathComponent("history/assets.json"))
        }
        source.start { [weak self] in self?.changed() }
    }
    package func stop() {
        stopped = true; generation += 1
        source.stop()
    }
    deinit { source.stop() }
}

/// Says on the engine that `config.json` may have changed. Too often is harmless: the watcher waits for quiet and reads.
package protocol ConfigFileSource: AnyObject {
    func start(_ changed: @escaping () -> Void)
    func stop()
}

/// For a system without its own source yet: a look at the file every `interval` seconds (one call to the system).
package final class PolledFileSource: ConfigFileSource {
    private let path: String, interval: Double
    private var timer: Cancellation?, last: FileStamp?
    package init(path: String, interval: Double = 1) { self.path = path; self.interval = interval }
    private func look() -> FileStamp? { (try? Files.look(path))?.1 }
    package func start(_ changed: @escaping () -> Void) {
        guard timer == nil else { return }
        last = look()
        timer = AppEngine.loop.schedule(after: interval, repeating: interval) { [weak self] in
            guard let self else { return }
            let now = look()
            if now != last { last = now; changed() }
        }
    }
    package func stop() { timer?.cancel(); timer = nil }
}

extension ConfigWatcher.Environment {
    package static func live(store: ConfigurationStore, runtime: ConnectionRuntime) -> Self {
        let path = store.path
        return .init(reload: { done in store.reloadFromFile(runtime: runtime, completion: done) },
                     fileHash: {
                         guard let data = FileManager.default.contents(atPath: path) else { return nil }
                         return SHA256.hex(data)
                     },
                     emit: { $0.emit() }, after: { _ = AppEngine.loop.schedule(after: $0, $1) },
                     log: { print($0) })
    }
}
