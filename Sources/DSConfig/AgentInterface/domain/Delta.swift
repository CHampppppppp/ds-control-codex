import Foundation

/// What changed on screen between the snapshot before an action and the one after it.
///
/// Elements are paired first by the page's own node identity, then by id (an id carried over to a re-created node
/// names the same control), then by kind + label + link. Two elements that both
/// carry a node identity, and differ in it, are never paired by kind + label. A change keeps raw values (`nil` when there is none);
/// how "none" reads is the describer's business.
package enum PickDeltaDomain {
    package static func compute(before: CLIPickSnapshot, after: CLIPickSnapshot, actedElement: CLIPickElement?) -> CLIPickDelta {
        let pageChanged = before.source != after.source || before.appBundle != after.appBundle
            || before.pageURL != after.pageURL || before.pageTitle != after.pageTitle
        var pairing = Pairing(before: before.elements, acted: actedElement)
        if !pageChanged {
            pairing.pairByIdentity(after.elements)
            pairing.pairById(after.elements)
        }
        let added = pairing.pairByKey(after.elements)
        let removed = pairing.unpairedBefore
        let knownNotices = Set(before.notices)
        let notices = Array(after.notices.filter { !knownNotices.contains($0) }.prefix(4))
        let alreadySelected = actedElement?.state == "selected" && !pageChanged
            && added.isEmpty && removed.isEmpty && pairing.changes.isEmpty && notices.isEmpty
        return CLIPickDelta(
            generation: after.generation, pageChanged: pageChanged,
            appName: after.appName ?? after.appBundle, domain: after.domain, pageTitle: after.pageTitle,
            focus: after.elements.first(where: \.focused),
            added: Array(added.prefix(PickRegistry.maxDeltaAdded)), addedTotal: added.count,
            removed: Array(removed.prefix(PickRegistry.maxDeltaRemoved)), removedCount: removed.count,
            changed: Array(pairing.changes.prefix(PickRegistry.maxDeltaChanged)),
            notices: notices, targetAlreadySelected: alreadySelected,
            snapshot: pageChanged ? after : nil
        )
    }

    private struct Pairing {
        let before: [CLIPickElement]
        let acted: CLIPickElement?
        var pairedBefore = Set<Int>()
        var pairedAfter = Set<Int>()
        var changes: [CLIPickElementChange] = []

        init(before: [CLIPickElement], acted: CLIPickElement?) {
            self.before = before
            self.acted = acted
        }

        var unpairedBefore: [CLIPickElement] { before.indices.filter { !pairedBefore.contains($0) }.map { before[$0] } }

        mutating func pairByIdentity(_ after: [CLIPickElement]) {
            var byIdentity: [Int: Int] = [:]
            for (i, el) in before.enumerated() { if let n = el.nodeIdentity, byIdentity[n] == nil { byIdentity[n] = i } }
            for (j, el) in after.enumerated() {
                guard let n = el.nodeIdentity, let i = byIdentity[n], !pairedBefore.contains(i) else { continue }
                pairedBefore.insert(i)
                pairedAfter.insert(j)
                record(before[i], el)
            }
        }

        /// Pairs what is left by id: a re-created node that inherited its id is the same control.
        mutating func pairById(_ after: [CLIPickElement]) {
            var byId: [String: Int] = [:]
            for (i, el) in before.enumerated() where !pairedBefore.contains(i) { byId[el.id] = byId[el.id] ?? i }
            for (j, el) in after.enumerated() where !pairedAfter.contains(j) {
                guard let i = byId[el.id], !pairedBefore.contains(i) else { continue }
                pairedBefore.insert(i)
                pairedAfter.insert(j)
                record(before[i], el)
            }
        }

        /// Pairs what is left by kind + label + link; returns the elements that have no partner (added).
        mutating func pairByKey(_ after: [CLIPickElement]) -> [CLIPickElement] {
            func key(_ el: CLIPickElement) -> String { "\(el.kind)\u{1F}\(el.label)\u{1F}\(el.href ?? "")" }
            var buckets: [String: [Int]] = [:]
            for (i, el) in before.enumerated() where !pairedBefore.contains(i) { buckets[key(el), default: []].append(i) }
            var added: [CLIPickElement] = []
            for (j, el) in after.enumerated() where !pairedAfter.contains(j) {
                let k = key(el)
                if let pos = buckets[k]?.firstIndex(where: { before[$0].nodeIdentity == nil || el.nodeIdentity == nil }) {
                    let i = buckets[k]!.remove(at: pos)
                    pairedBefore.insert(i)
                    record(before[i], el)
                } else {
                    added.append(el)
                }
            }
            return added
        }

        /// One change per element: its state, else its value, else its label.
        mutating func record(_ prev: CLIPickElement, _ cur: CLIPickElement) {
            let direct = acted.map { cur.id == $0.id || (cur.nodeIdentity != nil && cur.nodeIdentity == $0.nodeIdentity) } ?? false
            func change(_ field: CLIPickElementChange.Field, _ old: String?, _ new: String?) {
                changes.append(CLIPickElementChange(id: cur.id, kind: cur.kind, label: cur.label, field: field,
                                                    before: old, after: new, directTarget: direct))
            }
            if prev.state != cur.state {
                change(.state, prev.state, cur.state)
            } else if prev.valuePreview != cur.valuePreview {
                change(.value, prev.valuePreview, cur.valuePreview)
            } else if prev.label != cur.label {
                change(.label, prev.label.isEmpty ? nil : prev.label, cur.label.isEmpty ? nil : cur.label)
            }
        }
    }
}
