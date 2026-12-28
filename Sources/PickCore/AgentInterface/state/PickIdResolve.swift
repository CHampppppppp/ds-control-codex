// PICK-EGO state (device report 2026-12-03): an id the last list left out — from an earlier list, another page of the
// list, a filtered list, or an element a panel covered for a while — is resolved live once through the adapter before
// the checker refuses it. The page answers for an element it still holds (connected, not hidden); an app window is
// read once, which keeps every id it knows (`PickIdCarry`). One check, no retries; what is not found stays refused.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// The ids of `ids` that `snapshot` does not list, in order.
    package static func unlistedIds(_ ids: [String], in snapshot: LoadedSnapshot) -> [String] {
        ids.filter { id in !snapshot.entries.contains { $0.cli.id == id } }
    }

    /// `snapshot` with the unlisted ids of `ids` that are still there added (stored as the cache), and the words the
    /// reply adds (nil: none were unlisted, or none were found).
    package func resolveUnlisted(_ ids: [String], in snapshot: LoadedSnapshot, _ done: @escaping (LoadedSnapshot, String?) -> Void) {
        let missing = Self.unlistedIds(ids, in: snapshot)
        guard !missing.isEmpty else { done(snapshot, nil); return }
        let finish: (LoadedSnapshot) -> Void = { [self] resolved in
            let found = missing.filter { id in resolved.entries.contains { $0.cli.id == id } }
            if cached?.pid == resolved.pid, cached?.bundle == resolved.bundle { cached = resolved }
            done(resolved, found.isEmpty ? nil : Self.cliMsg("cli.pick.act.resolvedEarlier.status", ["ids": found.joined(separator: ", ")]))
        }
        if snapshot.source == "web" {
            resolveOnPage(missing, in: snapshot, finish)
        } else {
            resolveInWindow(missing, in: snapshot, finish)
        }
    }

    /// Web: the page is asked once per id (`element.resolve`, a read); a found element joins the list as it is now.
    private func resolveOnPage(_ missing: [String], in snapshot: LoadedSnapshot, _ done: @escaping (LoadedSnapshot) -> Void) {
        guard let page = webPage(for: snapshot) else { done(snapshot); return }
        var resolved = snapshot
        func next(_ index: Int) {
            guard index < missing.count else { done(resolved); return }
            page.resolve(missing[index]) { [self] reply in
                onMain { [self] in
                    switch reply {
                    case .success(let item):
                        if let item, let entry = Self.webEntry(item, viewport: snapshot.window.size), entry.cli.id == missing[index] {
                            resolved.entries.append(entry)
                        }
                    case .failure(let err):
                        // The id stays refused as stale; why the page could not say is logged, not dropped.
                        log(L10n.t("app.agentPick.log.webUpkeepFailed", ["command": "element.resolve", "error": err.reason]))
                    }
                    next(index + 1)
                }
            }
        }
        next(0)
    }

    /// App: only ids this session handed out are looked for; the window is read once and keeps their ids.
    private func resolveInWindow(_ missing: [String], in snapshot: LoadedSnapshot, _ done: @escaping (LoadedSnapshot) -> Void) {
        let handedOut = Set(snapshot.idByIdentity.values)
        guard let ax = axSource, missing.contains(where: handedOut.contains) else { done(snapshot); return }
        ax.refresh(screens: screens()) { [self] fresh in
            onMain { [self] in
                guard let fresh, fresh.pid == snapshot.pid else { done(snapshot); return }
                done(refreshAXSnapshot(base: snapshot, fresh: fresh))
            }
        }
    }
}
