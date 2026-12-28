import XCTest
@testable import DSConfig

/// PICK-EGO collaboration ("same page"): every `dsctl pick` reply opens with what the person changed since the Agent's
/// last call; a refusal saying the person changed or kept changing the screen carries what changed meanwhile.
final class PickPersonReplyTests: XCTestCase {
    /// A line in the language of `dsctl` replies.
    func cli(_ key: String) -> String { L10n.using(CLIEngine.language) { L10n.t(key) } }

    static let share = CLIPickElement(id: "1:3", kind: "button", label: "Share", position: "top", rect: [1, 1, 10, 10], actions: ["press"])

    func testEveryCallAsksOnceAndOpensWithThePersonsSection() {
        let host = PickLabHost()
        host.personChanges = [CLIPickPersonChanges(
            actions: [CLIPickPersonAction(kind: "press", label: "Send", target: "Mail")], actionsTotal: 1,
            inputCount: 12, inputApps: ["Mail"], frontBefore: "Mail", frontAfter: "Notes",
            delta: CLIPickDelta(generation: 1, pageChanged: false, added: [Self.share], addedTotal: 1))]
        let reply = host.run("pick")
        XCTAssertEqual(host.personAsks, 1)
        XCTAssertEqual(reply.lines.first, cli("cli.pick.person.title.status"))
        XCTAssertTrue(reply.text.contains("Send") && reply.text.contains("Mail") && reply.text.contains("Notes"), reply.text)
        XCTAssertTrue(reply.text.contains("Share"), reply.text)
        XCTAssertTrue(reply.text.contains("New Chat"), "the list follows: \(reply.text)")
        let data = reply.data["personChanges"] as? [String: Any]
        XCTAssertEqual(data?["inputCount"] as? Int, 12)
        XCTAssertEqual(data?["frontAfter"] as? String, "Notes")
        XCTAssertEqual((data?["actions"] as? [[String: Any]])?.first?["kind"] as? String, "press")
        XCTAssertNotNil(data?["delta"])
    }

    func testNothingFromThePersonLeavesTheReplyAsItWas() {
        let host = PickLabHost()
        let reply = host.run("pick 1:0")
        XCTAssertEqual(host.personAsks, 1)
        XCTAssertNil(reply.data["personChanges"])
        XCTAssertFalse(reply.text.contains(cli("cli.pick.person.title.status")))
    }

    func testAPersonRefusalAsksAgainAndCarriesWhatChangedMeanwhile() {
        let host = PickLabHost()
        host.nextOutcome = .refused(code: "CHANGED_BY_PERSON", reason: "screen changed", otherElement: nil)
        host.personChanges = [nil, CLIPickPersonChanges(inputCount: 4, inputApps: ["Safari"],
                                                        delta: CLIPickDelta(generation: 1, pageChanged: false, removedCount: 1))]
        let reply = host.run("pick 1:0")
        XCTAssertEqual(host.personAsks, 2)
        XCTAssertEqual(reply.code, "CHANGED_BY_PERSON")
        XCTAssertEqual(reply.lines.first, cli("cli.pick.person.title.status"))
        XCTAssertTrue(reply.text.contains("screen changed"), reply.text)
        XCTAssertTrue(reply.text.contains(cli("cli.pick.changedByPerson.hint")), reply.text)

        host.nextOutcome = .refused(code: "PERSON_BUSY", reason: "busy", otherElement: nil)
        host.personChanges = [CLIPickPersonChanges(inputCount: 2, inputApps: ["Safari"]), CLIPickPersonChanges(inputCount: 3, inputApps: ["Notes"])]
        let busy = host.run("pick scroll down")
        XCTAssertEqual(busy.code, "PERSON_BUSY")
        let data = busy.data["personChanges"] as? [String: Any]
        XCTAssertEqual(data?["inputCount"] as? Int, 5, "before the call and while it waited, together")
        XCTAssertEqual(data?["inputApps"] as? [String], ["Safari", "Notes"])
        XCTAssertTrue(busy.text.contains(cli("cli.pick.personBusy.hint")), busy.text)
    }

    func testThePersonsChangesFollowedByLaterOnesAddUp() {
        let a = CLIPickPersonChanges(actions: [CLIPickPersonAction(kind: "scroll")], actionsTotal: 1, inputCount: 1, inputApps: ["A"],
                                     frontBefore: "A", frontAfter: "B", readFailure: "no read")
        let b = CLIPickPersonChanges(inputCount: 2, inputApps: ["B"], frontBefore: "B", frontAfter: "C",
                                     delta: CLIPickDelta(generation: 2, pageChanged: false))
        let both = a.followed(by: b)
        XCTAssertEqual(both.actionsTotal, 1)
        XCTAssertEqual(both.inputCount, 3)
        XCTAssertEqual(both.frontBefore, "A")
        XCTAssertEqual(both.frontAfter, "C")
        XCTAssertNotNil(both.delta)
        XCTAssertNil(both.readFailure, "the later read is the screen now")
    }

    func testUserActiveIsGoneAndTheNewCodesHaveHints() {
        XCTAssertNil(PickRegistry.refusalHints["USER_ACTIVE"])
        XCTAssertEqual(PickRegistry.refusalHints["CHANGED_BY_PERSON"], "cli.pick.changedByPerson.hint")
        XCTAssertEqual(PickRegistry.refusalHints["PERSON_BUSY"], "cli.pick.personBusy.hint")
        XCTAssertLessThan(PickRegistry.personBusySeconds, ToolWire.pickClientTimeout - 60, "a held act answers before dsctl stops waiting")
        XCTAssertGreaterThanOrEqual(PickRegistry.personQuietSeconds, 1)
        XCTAssertLessThanOrEqual(PickRegistry.personQuietSeconds, 2)
    }
}
