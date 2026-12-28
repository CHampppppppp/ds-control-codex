// PICK-EGO state/adapters/web: acting on one page element. D1: the page only checks the element (visible, enabled,
// not inert, on screen, hit-test is the element); the App clicks the `realClick` point for real. A refusal from that
// check is said as it is and never retried.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package func performWeb(_ proof: Announced, snapshot: LoadedSnapshot, entry: TargetEntry, action: String, text: String?, keepWebOverlay: Bool,
                    _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void) {
        guard let page = webPage(for: snapshot) else { done(.failure(Self.webDisconnected(snapshot.appName))); return }
        let close = { if !keepWebOverlay { page.upkeep("hints.close") } }
        switch action {
        case "new-tab":
            guard let href = entry.cli.href, page.openURL(href) else {
                close()
                done(.failure(CLIPickListError(code: "UNSUPPORTED_ACTION", reason: Self.cliMsg("cli.pick.err.noLinkUrl.error", ["id": entry.cli.id]))))
                return
            }
            close()
            done(.success(ActionExecInfo(fallback: false, fallbackReason: nil, focused: false)))
        case "fill", "insert":
            webInput(proof, page: page, snapshot: snapshot, entry: entry, action: action, text: text ?? "", keepWebOverlay: keepWebOverlay, done)
        default:
            webActivate(proof, page: page, snapshot: snapshot, entry: entry, focusOnly: action == "focus", keepWebOverlay: keepWebOverlay, done)
        }
    }

    private func webInput(_ proof: Announced, page: PickWebPage, snapshot: LoadedSnapshot, entry: TargetEntry, action: String, text: String,
                          keepWebOverlay: Bool, _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void) {
        let args: [String: Any] = ["id": entry.cli.id, "mode": action, "text": text, "keepOverlay": keepWebOverlay]
        page.request("element.input", page.args(args)) { [self] raw in
            onMain { [self] in
                switch raw {
                case .failure(let error) where PickWebError.remote(error).map({ PickWebError.baseCode($0.code) }) == "VALUE_NOT_SET":
                    // D1: the page's one write did not take; the App pastes for real and restores the clipboard.
                    let why = PickWebError.remoteReply(error)?["why"] as? String
                    webPasteInstead(proof, page: page, snapshot: snapshot, entry: entry, mode: action == "insert" ? .insert : .fill,
                                    text: text, why: why, done)
                case .failure(let error):
                    page.upkeep("hints.close")
                    done(.failure(PickWebError.element(error, element: entry.cli, appName: page.appName,
                                                       fallbackKey: "cli.pick.err.webInputFailed.error")))
                case .success(let dict):
                    let usedFallback = dict["fallback"] as? Bool ?? false
                    if usedFallback { emitWebCue(.fallback, panForEntry(entry, in: snapshot)) }
                    var info = ActionExecInfo(
                        fallback: usedFallback, fallbackReason: dict["fallbackReason"] as? String, focused: true,
                        fillStatus: dict["fillStatus"] as? String,
                        valuePreview: (dict["valuePreview"] as? String) ?? ((dict["activated"] as? [String: Any])?["valuePreview"] as? String))
                    info.notes = Self.webActionNotes(dict)
                    done(.success(info))
                }
            }
        }
    }

    /// F12 / D1 write fallback: the field is focused by a real click (the page's own actionability check first),
    /// the text pasted with ⌘V and the person's clipboard put back; the reply says `Fallback used:` with the page's
    /// reason, and the read back after the act checks what the field holds.
    private func webPasteInstead(_ proof: Announced, page: PickWebPage, snapshot: LoadedSnapshot, entry: TargetEntry, mode: PickTextMode,
                                 text: String, why: String?, _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void) {
        page.act("element.locate", ["id": entry.cli.id], element: entry.cli, fallbackKey: "cli.pick.err.webInputFailed.error") { [self] reply in
            onMain { [self] in
                switch reply {
                case .failure(let err):
                    page.upkeep("hints.close")
                    done(.failure(err))
                case .success(let dict):
                    guard let point = PickWebActivation(dict).realClick else {
                        page.upkeep("hints.close")
                        done(.failure(CLIPickListError(code: "NOT_PICKABLE",
                                                       reason: Self.cliMsg("cli.pick.err.webNoClickPoint.error", ["id": entry.cli.id]))))
                        return
                    }
                    checkCover(at: point, snapshot: snapshot, entry: entry) { [self] cover in
                        switch cover {
                        case .failure(let covered):
                            page.upkeep("hints.close")
                            done(.failure(covered))
                        case .success(let note):
                            pasteAt(proof, point, snapshot: snapshot, entry: entry, mode: mode, text: text, why: why, note: note, done)
                        }
                    }
                }
            }
        }
    }

    private func pasteAt(_ proof: Announced, _ point: CGPoint, snapshot: LoadedSnapshot, entry: TargetEntry, mode: PickTextMode,
                         text: String, why: String?, note: String?, _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void) {
        realClick(proof, point)
        pasteText(proof, text, mode) { [self] in
            onMain { [self] in
                emitWebCue(.fallback, panForEntry(entry, in: snapshot))
                let reason = why.map(PickFacts.pageReason) ?? Self.cliMsg("cli.pick.fallbackNoReason.label")
                var info = ActionExecInfo(fallback: true,
                                          fallbackReason: Self.cliMsg("cli.pick.act.pastedInstead.status", ["reason": reason]),
                                          focused: true)
                info.notes = note.map { [$0] } ?? []
                done(.success(info))
            }
        }
    }

    private func webActivate(_ proof: Announced, page: PickWebPage, snapshot: LoadedSnapshot, entry: TargetEntry, focusOnly: Bool, keepWebOverlay: Bool,
                             _ done: @escaping (Result<ActionExecInfo, CLIPickListError>) -> Void) {
        let args: [String: Any] = ["id": entry.cli.id, "newTab": false, "focusOnly": focusOnly, "keepOverlay": keepWebOverlay]
        page.act("hints.activate", args, element: entry.cli, fallbackKey: "cli.pick.err.webActFailed.error") { [self] reply in
            onMain { [self] in
                switch reply {
                case .failure(let err):
                    page.upkeep("hints.close")
                    done(.failure(err))
                case .success(let dict):
                    let activation = PickWebActivation(dict)
                    if activation.focused || focusOnly {
                        done(.success(ActionExecInfo(fallback: false, fallbackReason: nil, focused: activation.focused)))
                        return
                    }
                    guard let point = activation.realClick else {
                        page.upkeep("hints.close")
                        done(.failure(CLIPickListError(code: "NOT_PICKABLE",
                                                       reason: Self.cliMsg("cli.pick.err.webNoClickPoint.error", ["id": entry.cli.id]))))
                        return
                    }
                    checkCover(at: point, snapshot: snapshot, entry: entry) { [self] cover in
                        switch cover {
                        case .failure(let covered):
                            page.upkeep("hints.close")
                            done(.failure(covered))
                        case .success(let note):
                            realClick(proof, point)
                            var info = ActionExecInfo(fallback: false, fallbackReason: nil, focused: false)
                            info.notes = note.map { [$0] } ?? []
                            done(.success(info))
                        }
                    }
                }
            }
        }
    }

    /// A refused `page.scroll`, as the reply says it: the tab or the area gone, the area not scrolling, or the page's error.
    package static func webScrollRefusal(_ err: Error, within: String?, appName: String?) -> CLIPickListError {
        switch PickWebError.remote(err).map({ PickWebError.baseCode($0.code) }) {
        case "stale-id" where within != nil:
            return CLIPickListError(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.scrollAreaGone.error", ["id": within ?? ""]))
        case "tab-changed", "stale-id":
            return CLIPickListError(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.tabChangedScroll.error"))
        case "not-scrollable":
            return CLIPickListError(code: "NOT_SCROLLABLE", reason: cliMsg("cli.pick.notScrollable.error", ["id": within ?? ""]))
        default:
            return PickWebError.classify(err, appName: appName, fallbackKey: "cli.pick.err.webScrollFailed.error")
        }
    }

    /// F32: the page's hit test sees only the page. Just before the real click, one accessibility hit test at the point
    /// says which app the click would reach; the browser itself (or one of its helper processes) clicks, another app
    /// refuses (the Dock with its own hint). No answer there: the window list (normal windows only), said in the reply.
    private func checkCover(at point: CGPoint, snapshot: LoadedSnapshot, entry: TargetEntry,
                            _ done: @escaping (Result<String?, CLIPickListError>) -> Void) {
        let decide: (PickPointAnswer) -> Void = { [self] answer in
            onMain { [self] in
                let verdict = PickCover.decide(answer, targetPid: snapshot.pid, ownPid: ownPid, window: { self.windowOwnerAt(point) })
                done(Self.coverResult(verdict, entry: entry))
            }
        }
        guard let ax = axSource else {
            decide(PickPointAnswer(hit: .unanswered(reason: "no-accessibility-source"), target: nil))
            return
        }
        ax.pointOwner(at: point, target: snapshot.pid, decide)
    }

    /// The cover verdict as the reply says it: a refusal, or the note that the window list was used.
    package static func coverResult(_ verdict: PickCover.Verdict, entry: TargetEntry) -> Result<String?, CLIPickListError> {
        switch verdict {
        case .clear(let fallback):
            return .success(fallback.map { cliMsg("cli.pick.act.coverWindowList.status", ["reason": coverReason($0)]) })
        case .covered(let by, let dock):
            let el = entry.cli
            let values: [String: Any] = ["id": el.id, "kind": el.kind, "label": labelOrUnnamed(el.label),
                                         "by": by ?? cliMsg("cli.pick.obscuredByUnknown.label")]
            return .failure(CLIPickListError(code: dock ? "OBSCURED_BY_DOCK" : "OBSCURED",
                                             reason: cliMsg("cli.pick.err.obscured.error", values)))
        }
    }

    /// Why the hit test gave no answer, in words.
    package static func coverReason(_ code: String) -> String {
        let keys = ["no-accessibility-source": "cli.pick.cover.noSource.label", "no-element-at-point": "cli.pick.cover.noElement.label",
                    "hit-test-failed": "cli.pick.cover.failed.label", "no-pid": "cli.pick.cover.noPid.label",
                    "own-window": "cli.pick.cover.ownWindow.label"]
        return keys[code].map { cliMsg($0) } ?? code
    }

    /// One `page.scroll` step: the pixels moved and, when the box did not move and the page scrolled instead, why.
    /// `within` (`--in`): the scroll area or element id whose box scrolls; nil: the page.
    package func webScrollStep(_ proof: Announced, snapshot: LoadedSnapshot, dx: Double, dy: Double, within: String? = nil,
                       _ done: @escaping (Result<(dx: Double, dy: Double, fallback: String?), CLIPickListError>) -> Void) {
        guard let page = webPage(for: snapshot) else { done(.failure(Self.webDisconnected(snapshot.appName))); return }
        var args: [String: Any] = ["dx": dx, "dy": dy]
        if let within { args["in"] = within }
        page.request("page.scroll", page.args(args)) { [self] reply in
            onMain {
                switch reply {
                case .failure(let err):
                    done(.failure(Self.webScrollRefusal(err, within: within, appName: snapshot.appName)))
                case .success(let dict):
                    let fallback = (dict["fallback"] as? Bool == true)
                        ? Self.cliMsg("cli.pick.act.scrollFallback.status", ["reason": (dict["fallbackReason"] as? String).map(PickFacts.pageReason) ?? Self.cliMsg("cli.pick.fallbackNoReason.label")]) : nil
                    done(.success(((dict["dx"] as? NSNumber)?.doubleValue ?? 0, (dict["dy"] as? NSNumber)?.doubleValue ?? 0, fallback)))
                }
            }
        }
    }
}
