import DSBase
import DSProtocol
import Foundation
import PAL
import PALTesting
import VoiceCoil
import WebWire
import XCTest
@testable import DSAudio
@testable import DSConfig
@testable import DSRuntime
@testable import PickCore
@testable import DSTesting

/// Device report 2026-12-03: ids seemed renumbered whenever a panel opened or closed, and an id from an earlier list
/// was refused as stale although the control was still on screen.
final class PickIdTests: XCTestCase {
    typealias Harness = AgentPickHarness
    typealias Item = PickIdCarry.Item

    let rects = [CGRect(x: 80, y: 120, width: 140, height: 32), CGRect(x: 320, y: 120, width: 140, height: 32),
                 CGRect(x: 680, y: 540, width: 140, height: 32)]
    let labels = ["Session A", "Session B", "Settings"]
    let popover = [CGRect(x: 400, y: 300, width: 100, height: 30)]

    private func listedIds(_ h: Harness, refresh: Bool) -> [String] {
        var ids: [String] = []
        h.service.pickList(refresh: refresh) { if case .success(let s) = $0 { ids = s.elements.map(\.id) } }
        return ids
    }

    // MARK: (c) native: a popover or sheet takes the read for a while

    func testAppIdsComeBackUnchangedAfterAPopoverClosed() throws {
        let h = try Harness()
        XCTAssertEqual(listedIds(h, refresh: false), ["1:0", "1:1", "1:2"])
        h.ax.refreshAnswer = pickSnapshot(popover, identities: [9], labels: ["Popover OK"], generation: 2)
        XCTAssertEqual(listedIds(h, refresh: true), ["1:3"], "the popover's button is new")
        h.ax.refreshAnswer = pickSnapshot(rects, identities: [1, 2, 3], labels: labels, generation: 3)
        XCTAssertEqual(listedIds(h, refresh: true), ["1:0", "1:1", "1:2"], "the window's controls keep their ids")
    }

    func testAReCreatedAppElementInheritsItsIdOnlyWhenItsFingerprintIsUnique() {
        var known: [Int: String] = [1: "1:0", 2: "1:1", 3: "1:2", 4: "1:3"]
        var next = 10
        let mint: () -> String = { next += 1; return "1:\(next)" }
        let base = [Item(id: "1:0", identity: 1, kind: "select", label: "Status"), Item(id: "1:1", identity: 2, kind: "button", label: "Delete"),
                    Item(id: "1:2", identity: 3, kind: "button", label: "Delete"), Item(id: "1:3", identity: 4, kind: "button", label: "Save")]
        // Every node re-created (new identities). "Status" and "Save" are unique: they keep their ids. The two "Delete"
        // buttons cannot be told apart: new ids. A label that changed ("Save" → "Saved") is another control.
        let fresh = [Item(identity: 21, kind: "select", label: "Status"), Item(identity: 22, kind: "button", label: "Delete"),
                     Item(identity: 23, kind: "button", label: "Delete"), Item(identity: 24, kind: "button", label: "Saved")]
        let ids = PickIdCarry.assign(fresh: fresh, base: base, known: &known, mint: mint)
        XCTAssertEqual(ids, ["1:0", "1:11", "1:12", "1:13"])
        XCTAssertEqual(known[21], "1:0")
        XCTAssertNil(known[1], "the old identity no longer names the id it gave away")
        // A known identity coming back keeps its id even when it was absent from the read before.
        var later = known
        let back = PickIdCarry.assign(fresh: [Item(identity: 4, kind: "button", label: "Save")], base: [], known: &later, mint: mint)
        XCTAssertEqual(back, ["1:3"])
    }

    // MARK: (a) an id the last list left out

    func testAnAppIdFromAnEarlierListIsResolvedByOneFreshRead() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        _ = listedIds(h, refresh: false)
        h.ax.refreshAnswer = pickSnapshot(popover, identities: [9], labels: ["Popover OK"], generation: 2)
        _ = listedIds(h, refresh: true)
        // The popover closed on its own; the Agent still holds 1:2 from the first list.
        h.ax.refreshAnswer = pickSnapshot(rects, identities: [1, 2, 3], labels: labels, generation: 3)
        let refreshesBefore = h.ax.refreshes
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:2"], action: "press")) { out = $0 }
        h.runTimers()
        guard case let .acted(_, el, _, _, _, _, _, _) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertEqual(el.id, "1:2")
        XCTAssertEqual(el.label, "Settings")
        XCTAssertEqual(h.ax.activated, [3])
        XCTAssertTrue(el.actionNotes.contains(AgentPickService.cliMsg("cli.pick.act.resolvedEarlier.status", ["ids": "1:2"])), "\(el.actionNotes)")
        XCTAssertGreaterThanOrEqual(h.ax.refreshes - refreshesBefore, 1)
    }

    func testAnAppIdNeverHandedOutIsRefusedWithoutARead() throws {
        let h = try Harness()
        _ = listedIds(h, refresh: false)
        let refreshesBefore = h.ax.refreshes
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:9"], action: "press")) { out = $0 }
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected a refusal") }
        XCTAssertEqual(code, "STALE_ELEMENT")
        XCTAssertEqual(h.ax.refreshes, refreshesBefore, "nothing to look for: no read")
    }

    func testAWebIdLeftOutOfTheListIsAskedOnceAndActedOn() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        _ = listedIds(h, refresh: false)
        h.web.commandReplies["element.resolve"] = ["item": [
            "id": "1:7", "kind": "select", "label": "Priority", "valuePreview": "High", "context": "Filters",
            "rect": ["left": 400.0, "top": 200.0, "width": 120.0, "height": 28.0],
        ] as [String: Any]]
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:7"], action: "press")) { out = $0 }
        h.runTimers()
        guard case let .acted(_, el, _, _, _, _, _, _) = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertEqual(el.label, "Priority")
        XCTAssertEqual(el.context, "Filters")
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "element.resolve" }.count, 1, "one check, no retries")
        XCTAssertEqual(h.web.sentCommands.first { $0.0 == "element.resolve" }?.1["id"] as? String, "1:7")
        XCTAssertTrue(el.actionNotes.contains(AgentPickService.cliMsg("cli.pick.act.resolvedEarlier.status", ["ids": "1:7"])))
        // §3: the reply echoes what was acted on: kind, label, its value and where it sits.
        let reply = PickDescriber.outcome(out!, requestedIds: ["1:7"])
        XCTAssertTrue(reply.lines[0].contains("select") && reply.lines[0].contains("Priority"), reply.lines[0])
        XCTAssertTrue(reply.lines.contains(L10n.t("cli.pick.acted.value.status", ["value": "High"])), "\(reply.lines)")
        XCTAssertTrue(reply.lines.contains(L10n.t("cli.pick.acted.context.status", ["context": "Filters"])), "\(reply.lines)")
    }

    func testAWebIdThePageNoLongerHoldsStaysStale() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        _ = listedIds(h, refresh: false)
        h.web.remoteFailures["element.resolve"] = .remote("stale-id")
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:7"], action: "press")) { out = $0 }
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected a refusal") }
        XCTAssertEqual(code, "STALE_ELEMENT")
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "element.resolve" }.count, 1)
        XCTAssertFalse(h.logs.contains { $0.contains("element.resolve") }, "gone is an answer, not a failure")
    }

    // MARK: §3 lists tell neighbouring dropdowns apart

    func testListRowsCarryAFieldsContext() {
        var status = CLIPickElement(id: "1:3", kind: "select", label: "Status", position: "top", rect: [0, 0, 1, 1], actions: ["press"],
                                    valuePreview: "Open")
        status.context = "Filters"
        let rows = PickFacts.rows([status])
        XCTAssertEqual(rows[0][2], L10n.t("cli.pick.row.inContext.label", ["name": "Status = Open", "context": "Filters"]))
        XCTAssertEqual(PickFacts.filter([status], query: "filters", kinds: nil).count, 1, "the context is searchable")
    }
}
