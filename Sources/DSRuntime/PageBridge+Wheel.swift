import DSBase
import DSConfig
import Foundation

/// CFG-WHEEL: the 技能轮 page's commands. The wheels themselves are saved like any setting (`applyConfig`); these only
/// bring a picture into `assets/wheel/`, show one, and play the wheel's events from the page.
extension PageBridge {
    package static let wheelCommands: [String: Command] = [
        /// Opens a file panel for one PNG or SVG; copies it into `assets/wheel/` and answers its path and data URL.
        "wheelImportImage": .init([]) { request in
            do {
                guard let source = WheelImages.pick() else { request.finish(true, ["path": NSNull()]); return }
                let path = try WheelImages.importImage(source, into: Assets.shared)
                request.finish(true, ["path": path, "url": try Assets.shared.imageURL(path)])
            } catch let failure as Assets.Failure { request.fail("INVALID_ASSET", failure.description) }
            catch { request.fail("IO_ERROR", error.localizedDescription) }
        },
        /// X1 (issue #12): an App's own icon as a droplet picture, for a droplet that opens that App. `path` is null when
        /// the target is not an App on this computer (a website, a file, an App not installed).
        "wheelAppIcon": .init(["target"]) { request in
            guard let target = request.payload["target"] as? String, !target.isEmpty, target.utf8.count <= 1024 else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.wheel.appIcon.target.error")); return
            }
            do {
                guard let path = try WheelImages.appIcon(target, into: Assets.shared) else { request.finish(true, ["path": NSNull()]); return }
                request.finish(true, ["path": path, "url": try Assets.shared.imageURL(path)])
            } catch let failure as Assets.Failure { request.fail("INVALID_ASSET", failure.description) }
            catch { request.fail("IO_ERROR", error.localizedDescription) }
        },
        /// The data URL of an image asset the page shows (a droplet's picture).
        "wheelImage": .init(["path"]) { request in
            guard let path = request.payload["path"] as? String, path.utf8.count <= 512 else { request.fail("INVALID_MESSAGE", L10n.t("app.assets.path.required.error")); return }
            do { request.finish(true, ["url": try Assets.shared.imageURL(path)]) }
            catch { request.fail("INVALID_ASSET", (error as? Assets.Failure)?.description ?? L10n.t("app.assets.unreadable.error")) }
        },
        /// Plays one of the wheel's events (`wheel-open` … `wheel-cancel`), e.g. when the page shows what each feels like.
        "wheelEvent": .init(["name"], optional: ["pan"]) { request in
            guard let name = request.payload["name"] as? String, Names.wheel.events.contains(where: { $0.name == name }) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.wheel.unknown.error")); return
            }
            let pan = min(max((request.payload["pan"] as? NSNumber)?.doubleValue ?? 0, -1), 1)
            request.finish(true, ["played": HapticEvents.shared.emit(name, pan: pan)])
        },
    ]
}

/// An App's own icon where the page names the App. It goes to the page only: nothing is written down. Reading one may take the
/// system a while, so it is done off the engine, one after another, and what was found is kept while the program runs.
package enum AppIcons {
    private static let reader = DispatchQueue(label: "ds-control.app-icons", qos: .userInitiated)
    private static var kept: [String: String] = [:]          // on `reader`

    /// `done` on the engine, with a data URL; nil when `id` is no App on this computer or it has no icon the page can take.
    package static func icon(_ id: String, _ done: @escaping (String?) -> Void) {
        reader.async {
            if kept[id] == nil, let png = WheelImages.app(id)?.png(), png.count <= Assets.imageBytes {
                kept[id] = "data:image/png;base64," + png.base64EncodedString()
            }
            let found = kept[id]
            AppEngine.loop.post { done(found) }
        }
    }
}

/// CFG-WHEEL: droplet pictures, kept in `assets/wheel/` next to the configuration (design 5: PNG or SVG, ≤ 256 KB).
package enum WheelImages {
    /// The app's panel for one PNG or SVG; nil when it is cancelled.
    package static var pick: () -> URL? = { nil }

    /// Copies `source` into `assets/wheel/<name>.<ext>` (a new name if taken) and checks it as the configuration will.
    /// Returns the relative path a droplet's `image` takes. `stem`: the name to use instead of the file's own (AC-COVER
    /// B7: `dsctl wheel icon` hands over an inbox copy, named after the file the Agent gave).
    package static func importImage(_ source: URL, into assets: Assets, stem given: String? = nil) throws -> String {
        let ext = source.pathExtension.lowercased()
        guard Assets.Kind.image.extensions.contains(ext) else { throw Assets.Failure.kind }
        let bytes: Data
        do { bytes = try Data(contentsOf: source, options: .mappedIfSafe) } catch { throw Assets.Failure.unreadable }
        guard bytes.count <= Assets.imageBytes else { throw Assets.Failure.tooLarge }
        let folder = try directory(["assets", "wheel"], in: assets.root)
        let stem = name(given ?? source.deletingPathExtension().lastPathComponent)
        for n in 0..<1000 {
            let file = "\(n == 0 ? stem : "\(stem)-\(n)").\(ext)", url = folder.appendingPathComponent(file)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try bytes.write(to: url, options: .withoutOverwriting)
            let path = "assets/wheel/" + file
            do { _ = try assets.imageURL(path) } catch { try? FileManager.default.removeItem(at: url); throw error }
            return path
        }
        throw Assets.Failure.path(L10n.t("app.bridge.wheel.tooManyNames.error"))
    }
    /// An App on this computer: what its picture is named after (different Apps, different names), and its icon as a PNG.
    package struct App {
        package let name: String, png: () -> Data?
        package init(name: String, png: @escaping () -> Data?) { self.name = name; self.png = png }
    }
    /// X1: the App of an `open:` target: one this system knows by that name, or a path to one. nil for anything else.
    package static var app: (String) -> App? = { _ in nil }
    /// X1 (issue #12): the App's own icon, as a PNG in `assets/wheel/app-<name>.png`; the same App's icon saved before is
    /// used again. nil when `target` is no App on this computer.
    package static func appIcon(_ target: String, into assets: Assets) throws -> String? {
        guard let app = app(target) else { return nil }
        let stem = name("app-" + app.name)
        let path = "assets/wheel/\(stem).png"
        if (try? assets.imageURL(path)) != nil { return path }
        guard let png = app.png() else { throw Assets.Failure.unreadable }
        let folder = try directory(["assets", "wheel"], in: assets.root)
        let url = folder.appendingPathComponent(stem + ".png")
        try png.write(to: url, options: .atomic)
        do { _ = try assets.imageURL(path) } catch { try? FileManager.default.removeItem(at: url); throw error }
        return path
    }
    /// A safe file name: ASCII letters, digits, `-` and `_` (others become `-`), at most 40, never empty.
    package static func name(_ raw: String) -> String {
        let mapped = String(raw.lowercased().unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") ? Character($0) : "-" })
        let trimmed = mapped.split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-").prefix(40)
        return trimmed.isEmpty ? "image" : Files.namesDevice(String(trimmed)) ? "\(trimmed)-image" : String(trimmed)
    }
    /// Each folder made if missing; none may be a symbolic link or someone else's.
    private static func directory(_ parts: [String], in root: URL) throws -> URL {
        if !FileManager.default.fileExists(atPath: root.path) { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        var cursor = root
        for part in parts {
            cursor.appendPathComponent(part, isDirectory: true)
            var found = try? Files.facts(cursor.path)
            if found == nil {
                try FileManager.default.createDirectory(at: cursor, withIntermediateDirectories: false)
                found = try? Files.facts(cursor.path)
            }
            guard let found else { throw Assets.Failure.missing }
            guard found.kind == .folder else { throw found.kind == .link ? Assets.Failure.link : Assets.Failure.notFile }
            guard found.ownedByThisUser else { throw Assets.Failure.owner }
        }
        return cursor
    }
}
