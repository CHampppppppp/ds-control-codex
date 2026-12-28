import AppKit
import WebKit
import XCTest
@testable import DSRuntime
@testable import ds_pad

/// The real window with the real page, off the screen and without the application: `DS_WINDOW_LIVE=<the built ui folder>`.
/// Nothing is read from or written to the user's folders, and nothing comes to the front.
final class AppWindowLiveTests: XCTestCase {
    func testTheRealPageStartsAndStartsAgain() throws {
        guard let ui = ProcessInfo.processInfo.environment["DS_WINDOW_LIVE"] else { throw XCTSkip("set DS_WINDOW_LIVE to a built ui folder") }
        continueAfterFailure = false
        _ = NSApplication.shared
        var webs: [WKWebView] = [], heard: [String] = [], said: [String] = [], again: () -> Void = {}
        var webKit = AppWindowWebKit()
        let create = webKit.create
        webKit.create = { let web = create($0); webs.append(web); return web }
        let frame = NativeAppWindow(resources: AppResources(root: URL(fileURLWithPath: ui, isDirectory: true)), webKit: webKit)
        let page = AppWindowPage(frame, name: "DS Control Wireless", callbacks: .init(
            message: { data, _, _ in heard.append(((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["type"] as? String ?? "?") },
            visibility: { _ in }, failed: { said.append("failed") }, terminated: { said.append("terminated"); again() }, retry: { said.append("retry"); again() }, stale: {}))
        func wait(_ what: String, _ until: @escaping () -> Bool) {
            let end = Date().addingTimeInterval(15)
            while !until(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertTrue(until(), what)
        }
        /// The page says back that it is shown, then what it was told.
        var generation = 0, active = false
        again = { generation += 1; active = false; page.load(); page.messaging(true); page.activity(true, generation: generation) { active = $0 } }
        func told() -> [String: Any] {
            var answer: [String: Any]?
            frame.run("({number: window.__dsControlPageID, lock: window.__dsControlLanguage.lock, at: window.__dsControlLanguage.at, name: window.__dsControlName, low: typeof window.__dsControlPower.low, lights: document.documentElement.style.getPropertyValue('--lights-end'), drawn: document.body.innerText.length > 0})", []) {
                answer = $0.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            }
            wait("an answer") { answer != nil }
            return answer ?? [:]
        }
        again()
        XCTAssertFalse(active)
        wait("the first page") { active }
        let first = told()
        print("WINDOW first", first, heard)
        XCTAssertEqual(first["name"] as? String, "DS Control Wireless"); XCTAssertEqual(first["low"] as? String, "boolean"); XCTAssertNotEqual(first["lights"] as? String, "")
        wait("the page's requests") { !heard.isEmpty }
        var taken = false
        page.send(Data(#"{"version":1,"type":"status","payload":{}}"#.utf8)) { taken = true }; wait("a message taken") { taken }

        heard = []; frame.run("location.assign('dscontrol://app/index.html?language=en&at=settings/general')", []) { _ in }
        wait("the page in another language") { said == ["retry"] && active && !heard.isEmpty }
        let second = told()
        print("WINDOW language", second, heard)
        XCTAssertEqual(second["lock"] as? String, "en"); XCTAssertEqual(second["at"] as? String, "settings/general"); XCTAssertNotEqual(second["number"] as? String, first["number"] as? String)

        frame.run("location.reload()", []) { _ in }
        wait("the page again") { said == ["retry", "retry"] && active }
        let third = told()
        print("WINDOW reload", third)
        XCTAssertEqual(third["lock"] as? String, "en"); XCTAssertTrue(third["at"] is NSNull)

        // Its process ends, as when the system takes the memory back.
        let process = try XCTUnwrap(webs.last?.value(forKey: "_webProcessIdentifier") as? pid_t)
        XCTAssertGreaterThan(process, 1); kill(process, SIGKILL)
        wait("the page after its process ended") { said == ["retry", "retry", "terminated"] && active }
        print("WINDOW ended", told())
        XCTAssertEqual(webs.count, 4)
        page.fail(); page.messaging(false)
        frame.run("1", []) { XCTAssertNil($0); taken = false }; XCTAssertFalse(taken)
    }
}
