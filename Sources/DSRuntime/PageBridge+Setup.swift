import DSBase
import DSConfig
import Foundation

/// CFG-SETUP · the page's commands for the whole Setup and per-app Profiles with their assets (`SetupImport.swift`):
/// export (zip or folder), open a package and preview it, import, cancel, list backups, restore one.
/// Each step that ends plays its voice-coil cue (`SetupNames.swift`).
extension PageBridge {
    /// The system's panels, given by the app; until then every one is cancelled.
    package struct SetupPanels {
        /// Where to save: the suggested name without its ending, and whether as a zip file.
        package var save: (_ name: String, _ zip: Bool) -> URL?
        /// A package folder or zip file.
        package var open: () -> URL?
        package init(save: @escaping (_ name: String, _ zip: Bool) -> URL? = { _, _ in nil }, open: @escaping () -> URL? = { nil }) {
            self.save = save; self.open = open
        }
    }
    package static var setupPanels = SetupPanels()
    private static var importers: [ObjectIdentifier: SetupImporter] = [:]

    /// One importer per configuration store: the folder beside `config.json`, the store's configuration, its writes.
    package var setupImporter: SetupImporter {
        let key = ObjectIdentifier(store)
        if let found = Self.importers[key] { return found }
        let store = self.store, runtime = self.runtime
        let folder = URL(fileURLWithPath: store.path).deletingLastPathComponent()
        let made = SetupImporter(root: { folder }, current: { store.current }) { candidate, done in
            store.replace(candidate, expectedRevision: store.revision, runtime: runtime, completion: done)
        }
        Self.importers[key] = made
        return made
    }
    package static func setupCue(_ cue: SetupCue) { HapticEvents.shared.emit(cue.event) }
    /// A file name from the page: no folder parts, not hidden, at most 80 characters.
    package static func packageName(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), (1...80).contains(text.count),
              !text.contains("/"), !text.contains(":"), !text.hasPrefix("."),
              !text.unicodeScalars.contains(where: { $0.value < 0x20 }) else { return nil }
        return text
    }

    package static let setupCommands: [String: Command] = [
        /// `kind`: `setup` or `profile` (with `app`); `format`: `zip` or `folder`; `name`: the suggested file name.
        "setupExport": .init(["kind", "format"], optional: ["app", "name"]) { request in
            let kind = request.payload["kind"] as? String, format = request.payload["format"] as? String
            let app = request.payload["app"] as? String
            guard kind == "setup" || (kind == "profile" && app.map { (1...255).contains($0.utf8.count) } == true),
                  format == "zip" || format == "folder" else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.setup.export.error")); return }
            let name = packageName(request.payload["name"]) ?? (kind == "setup" ? L10n.t("app.bridge.setup.packageName.name") : app!)
            guard let url = setupPanels.save(name, format == "zip") else { request.finish(true, ["saved": false]); return }
            do {
                let importer = request.bridge.setupImporter, scope = kind == "profile" ? app : nil
                if format == "zip" {
                    try importer.exportZip(app: scope, name: name, to: url)
                } else {
                    try importer.export(app: scope, name: name, to: url)
                }
                setupCue(.exported)
                request.finish(true, ["saved": true, "file": url.lastPathComponent])
            } catch {
                setupCue(.rejected)
                request.fail("SETUP_FAILED", L10n.t("app.bridge.setup.exportFailed.error", ["error": error]))
            }
        },
        /// The open panel (a package folder or zip), then the checks and the preview; `preview` is null when cancelled.
        "setupOpen": .init([]) { request in
            guard request.bridge.store.phase == .idle else { request.fail("BUSY", L10n.t("app.bridge.setup.busy.error")); return }
            guard let url = setupPanels.open() else { request.finish(true, ["preview": NSNull()]); return }
            do {
                let plan = try request.bridge.setupImporter.open(url)
                setupCue(.preview)
                request.finish(true, ["preview": plan.preview])
            } catch {
                setupCue(.rejected)
                request.fail("SETUP_REJECTED", L10n.t("app.bridge.setup.importRejected.error", ["error": error]))
            }
        },
        "setupBackups": .init([]) { request in
            request.finish(true, ["backups": request.bridge.setupImporter.backups(), "keep": SetupPackage.keptBackups])
        },
        /// A backup checked and previewed like a package; `setupImport` with its token goes back to it.
        "setupRestore": .init(["id"]) { request in
            guard request.bridge.store.phase == .idle else { request.fail("BUSY", L10n.t("app.bridge.setup.busy.error")); return }
            guard let id = request.payload["id"] as? String else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.setup.backupID.error")); return }
            do {
                let plan = try request.bridge.setupImporter.openBackup(id)
                setupCue(.preview)
                request.finish(true, ["preview": plan.preview])
            } catch {
                setupCue(.rejected)
                request.fail("SETUP_REJECTED", L10n.t("app.bridge.setup.restoreRejected.error", ["error": error]))
            }
        },
        "setupImport": .init(["token"]) { request in
            guard let token = request.payload["token"] as? String else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.setup.token.error")); return }
            let importer = request.bridge.setupImporter, restoring = importer.pending?.preview["backup"] != nil
            importer.commit(token) { result in
                switch result {
                case .success(let backup):
                    setupCue(restoring ? .restored : .imported)
                    request.finish(true, ["backup": backup])
                case .failure(let error):
                    setupCue(.rejected)
                    let message = (error as? ConfigurationStore.Failure).map { PageBridge.failure($0)["message"] as? String ?? "" } ?? "\(error)"
                    request.fail("SETUP_REJECTED", L10n.t("app.bridge.setup.importRejected.error", ["error": message]))
                }
            }
        },
        "setupCancel": .init(["token"]) { request in
            let importer = request.bridge.setupImporter
            if importer.pending?.token == request.payload["token"] as? String {
                importer.discard()
                setupCue(.cancelled)
            }
            request.finish(true, [:])
        },
    ]
}
