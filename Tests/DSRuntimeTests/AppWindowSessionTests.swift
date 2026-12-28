import DSBase
import Foundation
import PALTesting
import XCTest
@testable import DSRuntime

/// The main window as the page sees it, with a surface that keeps what it is sent.
final class AppWindowSessionTests: XCTestCase {
    private final class Surface: AppWindowSurface {
        var sent: [[String: Any]] = [], done: (() -> Void)?, ready: ((Bool) -> Void)?, active = false, messaging = false
        func show() {}
        func load() {}
        func messaging(_ enabled: Bool) { messaging = enabled }
        func activity(_ active: Bool, generation: Int, completion: @escaping (Bool) -> Void) { self.active = active; ready = completion }
        func fail() {}
        func send(_ data: Data, completion: @escaping () -> Void) {
            sent.append((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]); done = completion
        }
        /// The page took what it was sent; the next one comes.
        func taken() { let was = done; done = nil; was?() }
        var types: [String] { sent.map { $0["type"] as? String ?? "answer" } }
    }
    private final class Page: PageReceiver {
        var valid = true
        func receive(_ data: Data, mainFrame: Bool, origin: URL, respond: @escaping (Data) -> Void) { respond(Data(#"{"id":"a"}"#.utf8)) }
        func invalidate() { valid = false }
    }

    func testThePageIsSentAnswersFirstOneThingAtATimeAndNothingWhileHidden() throws {
        let folder = Paths.standardized(Paths.currentFolder) + "/.build-page-" + UUID().uuidString
        try Files.makePrivateFolder(folder); defer { try? FileManager.default.removeItem(atPath: folder) }
        try Files.writePrivate(Data("page".utf8), to: folder + "/index.html")
        let clock = VirtualLoop(), surface = Surface(), page = Page()
        var callbacks: AppWindowCallbacks!, status = 0
        let window = AppWindow(resources: AppResources(root: URL(fileURLWithPath: folder)), makeBridge: { page }, snapshot: { status += 1; return ["n": status] },
                               liveInput: { ["buttons": ["cross"]] }, scheduler: .on(clock, clock: clock)) { callbacks = $0; return surface }
        window.show(); callbacks.visibility(true)
        XCTAssertTrue(surface.active); XCTAssertTrue(surface.messaging); XCTAssertEqual(surface.types, [])
        surface.ready?(true)
        XCTAssertEqual(surface.types, ["status"])
        callbacks.message(Data(), true, try XCTUnwrap(URL(string: "dscontrol://app/index.html")))
        XCTAssertEqual(surface.types, ["status"], "the page has not taken the last one")
        surface.taken(); surface.taken(); surface.taken()
        XCTAssertEqual(surface.types, ["status", "answer", "liveInput"])
        // The status is built four times a second; back from the system's settings, with the next sample.
        clock.advance(by: 0.04); surface.taken(); XCTAssertEqual(status, 1)
        callbacks.stale(); clock.advance(by: 0.04); XCTAssertEqual(status, 2)
        callbacks.visibility(false)
        let count = surface.sent.count
        clock.advance(by: 1); surface.taken()
        XCTAssertEqual(surface.sent.count, count); XCTAssertFalse(page.valid); XCTAssertFalse(surface.messaging)
    }
}
