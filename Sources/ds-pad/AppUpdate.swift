import Foundation
import PlatformHost

/// MAC-INSTALL (maintainer 2026-12-28): Finder does not replace an App that is running, so dragging a new version in failed until
/// DS Control had been quit by hand. While it runs, it notices the disk of a newer version being opened, asks once, puts
/// that version in its own place and opens it again. The first installation is still the drag.
/// A disk that brings nothing new is answered too: said nothing, it was dragged again and Finder refused again. And a disk that
/// has been answered is ejected, since opening its file once more tells nobody anything while it is still mounted.
enum AppUpdate {
    enum Failure: Error { case notOurs }

    struct Found { let app: URL, version: String, build: String, order: ComparisonResult }
    /// What a disk holds of us, and how it stands to `current` (both are `CFBundleVersion`, the time of the build):
    /// `orderedDescending` is newer than the running one. Nil when it does not hold DS Control.
    static func look(on disk: URL, over current: String) -> Found? {
        let app = disk.appendingPathComponent("DS Control.app")   // l10n: data (the bundle's name on the disk)
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == AppPolicy.bundleID,
              let build = info["CFBundleVersion"] as? String, let version = info["CFBundleShortVersionString"] as? String else { return nil }
        return Found(app: app, version: version, build: build, order: build.compare(current, options: .numeric))
    }
    /// What is done about the disks there: the newest of the newer ones is asked about; at launch, one with this very version
    /// has done its work and goes; one just opened that is not newer is answered.
    enum Step: Equatable { case ask, tell, eject, nothing }
    static func step(_ order: ComparisonResult, justOpened: Bool) -> Step {
        if order == .orderedDescending { return .ask }
        return justOpened ? .tell : order == .orderedSame ? .eject : .nothing
    }

    static func check(_ app: URL) throws {
        guard PlatformHost.isSignedAsThisApp(app) else { throw Failure.notOurs }
    }

    /// Copies `source` beside `installed`, checks the copy, and only then puts it in place. Whatever fails, `installed` stays or
    /// comes back. The download's flag goes only from the copy that was just checked.
    static func replace(_ installed: URL, with source: URL, check: (URL) throws -> Void = AppUpdate.check) throws {
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        let fresh = staging.appendingPathComponent("New.app"), old = staging.appendingPathComponent("Old.app")
        do {
            try files.copyItem(at: source, to: fresh)
            try check(fresh)
            AppInstallation.clearQuarantine(fresh)
            try files.moveItem(at: installed, to: old)
            do { try files.moveItem(at: fresh, to: installed) } catch { try files.moveItem(at: old, to: installed); throw error }
        } catch {
            // If the old App could not be put back, it is still in there: keep it.
            if files.fileExists(atPath: installed.path) { try? files.removeItem(at: staging) }
            throw error
        }
        try? files.removeItem(at: staging)
    }

    private static var asking = false
    /// `relaunch` quits and opens the App again; `quit` only quits. Off the package there is nothing to replace.
    static func watch(relaunch: @escaping () -> Void, quit: @escaping () -> Void, log: @escaping (String) -> Void) {
        let installed = Bundle.main.bundleURL
        guard installed.pathExtension == "app", let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        func answer(_ disks: [URL], justOpened: Bool) {
            let ours = disks.filter { $0.lastPathComponent.hasPrefix("DS Control") && !installed.path.hasPrefix($0.path + "/") }
            guard !asking, !ours.isEmpty else { return }
            asking = true
            // Reading and checking a whole App takes a moment; the controller must not wait for it.
            Thread.detachNewThread {
                let held = ours.compactMap { disk in look(on: disk, over: current).map { (disk: disk, found: $0) } }
                // Only what is signed as we are is asked about, spoken of or ejected.
                let all = held.filter { (try? check($0.found.app)) != nil }
                for one in all where step(one.found.order, justOpened: justOpened) == .eject { PlatformHost.eject(one.disk) }
                let newest = all.filter { step($0.found.order, justOpened: justOpened) == .ask }.max { $0.found.build.compare($1.found.build, options: .numeric) == .orderedAscending }
                let old = all.first { step($0.found.order, justOpened: justOpened) == .tell }
                AppEngine.loop.post {
                    if let newest {
                        update(newest.disk, newest.found)
                    } else if let old {
                        let same = old.found.order == .orderedSame
                        PlatformHost.ask(L10n.t(same ? "app.update.current.title" : "app.update.older.title"),
                                         same ? L10n.t("app.update.current.text", ["version": mine]) : L10n.t("app.update.older.text", ["version": old.found.version]), L10n.t("app.update.current.action"), nil) { _ in
                            asking = false; eject(old.disk)
                        }
                    } else {
                        if all.count < held.count { log("⬆️ 安装盘里的 DS Control 签名对不上，没有理会") }
                        asking = false
                    }
                }
            }
        }
        func eject(_ disk: URL) { Thread.detachNewThread { PlatformHost.eject(disk) } }
        func update(_ disk: URL, _ found: Found) {
            let later = L10n.t("app.update.later.action")
            PlatformHost.ask(L10n.t("app.update.title", ["version": found.version]), L10n.t("app.update.text"), L10n.t("app.update.action"), later) { yes in
                guard yes else { asking = false; eject(disk); return }
                Thread.detachNewThread {
                    let failure: Error?
                    do { try replace(installed, with: found.app); failure = nil } catch { failure = error }
                    AppEngine.loop.post {
                        asking = false
                        // The new version ejects the disk when it opens.
                        guard let failure else { log("⬆️ 已换成 \(found.version)，重新打开"); relaunch(); return }
                        log("⬆️ 没能更新到 \(found.version)：\(failure)")
                        PlatformHost.ask(L10n.t("app.update.failed.title"), L10n.t("app.update.failed.text"), L10n.t("app.update.failed.action"), later) { if $0 { quit() } }
                    }
                }
            }
        }
        PlatformHost.onDisk { answer([$0], justOpened: true) }
        // Opened before DS Control was: no notice comes for it.
        answer(PlatformHost.disks(), justOpened: false)
    }
}
