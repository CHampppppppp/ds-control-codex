// PICK-EGO D1 (refactor-design §三): one AX hit test before a real click. `AXUIElementCopyElementAtPosition` at the
// element's centre; the click reaches the element when what answers there is the element itself, something inside it,
// or a wrapper around it that is the same stop. Anything else is on top: say what. No waiting, no retries.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AXSource {
    /// How far up the parent chain the hit test looks (deep web content nests a few dozen levels).
    package static var hitTestDepth: Int { 40 }

    /// D1: can a real click at the centre of `identity` reach it now? One call, answered at once.
    package func hitTest(_ identity: Int, _ done: @escaping (AXHitResult) -> Void) {
        executor.async { [self] in
            guard let s = session, let found = s.found[identity] else { done(.failed(reason: "unknown-identity")); return }
            done(hitTestNow(found, screens: s.screens))
        }
    }

    package func hitTestNow(_ found: AXReader<T>.Found, screens: [CGRect]) -> AXHitResult {
        let centre = CGPoint(x: found.rect.midX, y: found.rect.midY)
        guard screens.contains(where: { $0.contains(centre) }) else { return .offscreen }
        let answer: T.Node?
        do { answer = try transport.element(at: centre) } catch { return .failed(reason: "hit-test-failed") }
        guard let hit = answer else { return .failed(reason: "no-element-at-point") }
        let info = try? transport.info(hit)
        let verdict = AXHitDecision.decide(target: found.node, hit: hit, hitAncestors: ancestors(of: hit, until: found.node),
                                           targetAncestors: ancestors(of: found.node, until: hit),
                                           hitFrame: info?.frame, targetRect: found.rect)
        guard verdict == .other else { return .ok(centre) }
        let name = [info?.title, info?.description, info?.value].compactMap { $0 }.first { !PickElement.fold($0).isEmpty }
        return .obscured(by: AXHitDecision.describe(role: info?.role?.rawValue, name: name))
    }

    /// `node`'s parents, nearest first, stopping after `stop` (included) or `hitTestDepth` levels.
    private func ancestors(of node: T.Node, until stop: T.Node) -> [T.Node] {
        var chain: [T.Node] = []
        var current = node
        while chain.count < Self.hitTestDepth, let parent = try? transport.element(current, .parent) {
            chain.append(parent)
            if parent == stop { break }
            current = parent
        }
        return chain
    }

    /// F32: the app a real click at `point` reaches, by the system-wide hit test (one call, answered at once), with
    /// the target app as the system names it (its helper processes count as the target).
    package func pointOwner(at point: CGPoint, target: ProcessID, _ done: @escaping (PickPointAnswer) -> Void) {
        executor.async { [self] in
            let hit: PickPointOwner
            do {
                if let node = try transport.element(at: point) {
                    hit = transport.process(of: node).map { .app(appIdentity($0) ?? PickPointApp(pid: $0)) } ?? .unanswered(reason: "no-pid")
                } else {
                    hit = .unanswered(reason: "no-element-at-point")
                }
            } catch {
                hit = .unanswered(reason: "hit-test-failed")
            }
            done(PickPointAnswer(hit: hit, target: appIdentity(target)))
        }
    }
}
