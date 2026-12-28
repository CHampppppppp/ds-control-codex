// PICK-EGO D1 (refactor-design §三): the pure decision of the hit test before a real click, apart from the calls into
// the interface tree (those are `AXSource.hitTest`, Sources/ds-pad/…/AXHitTest.swift). XP-113: shared by every system.
import Foundation
import DSBase
import PAL

/// The pure decision of the hit test, apart from the AX calls.
package enum AXHitDecision {
    package enum Verdict: Equatable { case target, inside, sameStopWrapper, other }

    /// `hitAncestors`: from the hit's parent upwards; `targetAncestors`: from the target's parent upwards.
    package static func decide<N: Hashable>(target: N, hit: N, hitAncestors: [N], targetAncestors: [N],
                                    hitFrame: CGRect?, targetRect: CGRect) -> Verdict {
        if hit == target { return .target }
        if hitAncestors.contains(target) { return .inside }
        if targetAncestors.contains(hit), let hitFrame, AXRoles.overlap(hitFrame, targetRect) >= AXRoles.sameStop {
            return .sameStopWrapper
        }
        return .other
    }

    /// A short description of what is on top: its role, and its name when it has one. (A role named the macOS way, with
    /// its `AX` prefix, reads the same.)
    package static func describe(role: String?, name: String?) -> String {
        let raw = role ?? UIRole.unknown.rawValue
        let kind = raw.hasPrefix("AX") ? String(raw.dropFirst(2)) : raw
        let label = name.map { PickElement.fold($0, limit: 40) } ?? ""
        return label.isEmpty ? kind : "\(kind) \"\(label)\""
    }
}

