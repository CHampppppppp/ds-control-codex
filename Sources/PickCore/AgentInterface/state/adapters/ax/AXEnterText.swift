// PICK-AGENT / PICK-EGO: `fill` / `insert` into an AX field, with a real read-back. One settled path:
// 1) `fill` writes `AXValue` and polls up to `axWriteSettleWait` for the app to commit it; a value equal to `text`
//    (or another new value: "transformed") ends it without typing a second copy.
// 2) Otherwise (`insert`, `AXValue` not settable, or the write ignored) it types once with key events, waits for
//    their delivery and reads back once settled. Typing in place of a `fill` write is a reported fallback.
// A value that cannot be read back is `"unverified"`, never `"exact"`. AX thread.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AXSource {
    /// PICK-AGENT: focuses an `.input` element and fills or inserts `text` (see the file comment).
    package func enterText(_ proof: Announced, _ text: String, mode: PickTextMode, identity: Int, _ done: @escaping (Outcome) -> Void) {
        executor.async { [self] in
            guard let found = session?.found[identity] else { done(.staleElement); return }
            guard found.kind == .input else { done(.refused(.notAnInput)); return }
            AXTextEntry(source: self, found: found, text: text, mode: mode, done: done).start()
        }
    }
}

/// One `enterText` run: what it started from, the fallbacks it took, and the read-back it ends with.
package final class AXTextEntry<T: AXTransport> {
    package let source: AXSource<T>
    package let found: AXReader<T>.Found
    package let text: String, mode: PickTextMode
    package let before: String?, secure: Bool
    package let done: (PickOutcome) -> Void
    package var fallbacks: [PickFallback] = []

    package init(source: AXSource<T>, found: AXReader<T>.Found, text: String, mode: PickTextMode, done: @escaping (PickOutcome) -> Void) {
        self.source = source; self.found = found; self.text = text; self.mode = mode; self.done = done
        let info = try? source.transport.info(found.node)
        before = info?.value
        secure = info?.subrole == .secureTextField
    }

    private var transport: T { source.transport }
    private var timing: AXSource<T>.Timing { source.timing }
    private func current() -> String? { (try? transport.info(found.node))?.value }

    package func start() {
        if transport.setBool(found.node, .focused, true) { afterFocused(); return }
        source.clickCentre(found, .clickToFocus, .focusNotSettable, refuse: done) { [self] in fallbacks.append($0); afterFocused() }
    }

    private func afterFocused() {
        guard mode == .fill else { typeOnce(); return }
        guard (try? transport.isSettable(found.node, .value)) == true else { typeInstead(.valueNotSettable); return }
        guard transport.setString(found.node, .value, text) else { typeInstead(.valueWriteRefused); return }
        pollWrite(0, previous: nil)
    }

    /// After an accepted `AXValue` write: wait (up to `axWriteSettleWait`) for the value to settle.
    private func pollWrite(_ waited: Double, previous: String?) {
        let maxSettle = timing.axWriteSettleWait, step = max(0.01, timing.axWriteSettlePoll)
        let now = current()
        if now == text { finish("exact", now); return }
        let late = waited + step > maxSettle + 1e-9
        if let now, now != before, maxSettle <= 0 || now == previous || late { finish("transformed", now); return }
        if !late { source.executor.after(step) { self.pollWrite(waited + step, previous: now) }; return }
        // The write was accepted, but the value cannot be read: do not type a second copy, say it is not known.
        guard now != nil else { finish("unverified", nil); return }
        typeInstead(.valueWriteIgnored)
    }

    private func typeInstead(_ reason: PickFallback.Reason) {
        fallbacks.append(PickFallback(code: .typedInsteadOfValue, reason: reason))
        typeOnce()
    }

    /// Key events once, then one settled read-back.
    private func typeOnce() {
        // Only send RightArrow in `.insert` when AX confirms a non-empty selection exists (nil -> false).
        let collapse = transport.hasNonEmptySelection(found.node) ?? false
        source.sendText(text, mode, collapse) { [self] in
            if timing.inputVerifyDelay <= 0 { let now = current(); finish(classify(now), now); return }
            let step = max(0.01, timing.inputVerifyPoll)
            source.executor.after(step) { self.pollTyped(step, previous: nil) }
        }
    }

    private func pollTyped(_ waited: Double, previous: String?) {
        let step = max(0.01, timing.inputVerifyPoll)
        let now = current()
        let reached = mode == .fill ? now == text : (text.isEmpty || now?.contains(text) == true)
        let settled = now != nil && now != before && now == previous
        if reached || settled || waited + step > timing.inputVerifyDelay + 1e-9 { finish(classify(now), now); return }
        source.executor.after(step) { self.pollTyped(waited + step, previous: now) }
    }

    /// The read-back against what was asked: nil (unreadable) is `"unverified"`.
    package func classify(_ after: String?) -> String {
        guard let after else { return "unverified" }
        let shouldChange = mode == .fill ? before != text : !text.isEmpty
        if let before, shouldChange, after == before { return "unchanged" }
        if mode == .fill, after != text { return "transformed" }
        if mode == .insert, !text.isEmpty, !after.contains(text) { return "transformed" }
        return "exact"
    }

    private func finish(_ status: String, _ value: String?) {
        done(PickOutcome(done: .focused, fillStatus: status,
                         valuePreview: value.flatMap { CLIPickElement.maskedValuePreview($0, secure: secure) },
                         fallbacks: fallbacks))
    }
}
