// PICK-EGO state/adapters/app (F32): is anything of another app on top of a page's real-click point? The decision and
// the types it reads, apart from the system calls (the hit test is `AXSource.pointOwner`, the window-list fallback
// `PickCover.topNormalWindow` in Sources/ds-pad/…/PickCover.swift). XP-113: shared by every system.
import Foundation
import PAL

/// An app as the system names it, for telling who answers a point.
package struct PickPointApp: Equatable {
    package var pid: ProcessID
    package var name: String?
    package var bundle: String?
    /// The app bundle's path; a helper process lives inside its app's bundle.
    package var bundlePath: String?
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(pid: ProcessID, name: String? = nil, bundle: String? = nil, bundlePath: String? = nil) {
        self.pid = pid; self.name = name; self.bundle = bundle; self.bundlePath = bundlePath
    }
}

/// Who answers a point in the accessibility hit test.
package enum PickPointOwner: Equatable {
    case app(PickPointApp)
    /// The test gave no answer: a code (`no-accessibility-source`, `no-element-at-point`, `hit-test-failed`, `no-pid`).
    case unanswered(reason: String)
}

/// The hit test's answer with the target app as the system names it (for its helper processes).
package struct PickPointAnswer: Equatable {
    package var hit: PickPointOwner
    package var target: PickPointApp?
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(hit: PickPointOwner, target: PickPointApp? = nil) {
        self.hit = hit; self.target = target
    }
}

package enum PickCover {
    package static let dockBundle = "com.apple.dock"

    package enum Verdict: Equatable {
        /// Nothing of another app is on top. `fallback`: the hit test gave no answer (its reason code) and the window
        /// list was used instead, which the reply says.
        case clear(fallback: String?)
        /// Another app answers there. `dock`: it is the Dock (its tiles or its visible area).
        case covered(by: String?, dock: Bool)
    }

    /// The decision. `window` is the window-list fallback (normal windows only), asked only when the hit test gave no
    /// answer or answered with this App itself (its glow and bubbles do not take clicks).
    package static func decide(_ answer: PickPointAnswer, targetPid: ProcessID, ownPid: ProcessID,
                       window: () -> (pid: ProcessID, name: String?)?) -> Verdict {
        let reason: String
        switch answer.hit {
        case .app(let hit) where hit.pid == ownPid:
            reason = "own-window"
        case .app(let hit):
            if sameApp(hit, targetPid: targetPid, target: answer.target) { return .clear(fallback: nil) }
            return .covered(by: hit.name, dock: hit.bundle == dockBundle)
        case .unanswered(let why):
            reason = why
        }
        guard let owner = window(), owner.pid != targetPid, owner.pid != ownPid else { return .clear(fallback: reason) }
        return .covered(by: owner.name, dock: false)
    }

    /// The target itself, or one of its helper processes (an app bundle inside the target's bundle).
    package static func sameApp(_ hit: PickPointApp, targetPid: ProcessID, target: PickPointApp?) -> Bool {
        if hit.pid == targetPid { return true }
        guard let root = target?.bundlePath, !root.isEmpty, let path = hit.bundlePath else { return false }
        let base = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(base)
    }
}
