import PALTesting
import XCTest
@testable import DSRuntime

/// When the main window's page may stop: what is decided from what the system says, without a window.
final class WindowInViewTests: XCTestCase {
    private let size = CGSize(width: 1180, height: 780)
    private func sight(front: Bool = false, seen: Bool = true, drawn: CGSize? = CGSize(width: 1180, height: 780)) -> WindowSight { .init(front: front, seen: seen, size: size, drawn: drawn) }

    func testWhatCountsAsInView() {
        XCTAssertTrue(sight().inView, "beside another app, on the second screen, in the same group: drawn whole, not in front")
        XCTAssertFalse(sight(drawn: CGSize(width: 115, height: 125)).inView, "Stage Manager's thumbnail")
        XCTAssertFalse(sight(seen: false).inView, "covered, or on another Space")
        XCTAssertTrue(sight(front: true, seen: false, drawn: nil).inView, "the user is in it")
        XCTAssertTrue(sight(drawn: nil).inView, "not told: as it always was")
    }

    func testItGoesAfterTwoLooksAndIsBackAtOnce() {
        let clock = VirtualLoop(); var now = sight(), said: [Bool] = []
        let view = WindowInView(look: { now }, scheduler: .on(clock, clock: clock)) { said.append($0) }
        view.opened(true); clock.advance(by: 2)
        XCTAssertEqual(said, [true])

        // Small for a moment, on its way.
        now = sight(drawn: CGSize(width: 300, height: 200)); view.check(); now = sight(); clock.advance(by: 2)
        XCTAssertEqual(said, [true])

        // Put aside; a request the page still waits for is answered first.
        view.ask("a"); now = sight(drawn: CGSize(width: 115, height: 125)); clock.advance(by: 2)
        XCTAssertEqual(said, [true])
        view.answer("a"); clock.advance(by: 0.5)
        XCTAssertEqual(said, [true, false])
        clock.advance(by: 5); XCTAssertEqual(said, [true, false], "said once")
        now = sight(front: true); view.check()
        XCTAssertEqual(said, [true, false, true], "back with the window's own notification, not with the next look")

        // An answer that never comes does not keep it.
        view.ask("b"); now = sight(seen: false); clock.advance(by: 9)
        XCTAssertEqual(said.count, 3)
        clock.advance(by: 2); XCTAssertEqual(said, [true, false, true, false])
        // Back in view without being in front: with the next look.
        now = sight(); clock.advance(by: 0.5); XCTAssertEqual(said.count, 5)

        view.opened(false); XCTAssertEqual(said.last, false)
        let count = said.count; clock.advance(by: 5); view.check()
        XCTAssertEqual(said.count, count, "closed, minimized or hidden stays so until it is shown")
    }
}
