import XCTest
@testable import PlatformWindows

final class WindowsDoubaoTests: XCTestCase {
    /// Start asks the state first and only starts when idle; an answer that is not a state is reported, not retried.
    func testStartOnlyFromIdleAndReportWhatIsNotAState() {
        var sent: [WindowsDoubao.Message] = [], state: Int32 = 0
        let doubao = WindowsDoubao(version: "v9", open: { nil }, send: { message, _ in
            sent.append(message); return message == .state ? state : 0
        })
        func start() -> WindowsDoubao.Failure? {
            let done = expectation(description: "start"); var got: WindowsDoubao.Failure?
            doubao.start { got = $0; done.fulfill() }
            wait(for: [done], timeout: 2); return got
        }
        XCTAssertNil(start())
        XCTAssertEqual(sent, [.state, .start, .showWave])
        sent = []; state = 3
        XCTAssertEqual(start(), .busy(3)); XCTAssertEqual(sent, [.state])
        sent = []; state = 0x1234_5678
        XCTAssertEqual(start(), .notAState(0x1234_5678)); XCTAssertEqual(sent, [.state])
        // Not started here (busy with the person's own dictation): a release leaves it alone.
        sent = []; let stopped = expectation(description: "stop")
        doubao.stop { _ in stopped.fulfill() }; wait(for: [stopped], timeout: 2)
        XCTAssertEqual(sent, [.stop], "the first start above was ours")
        sent = []; let again = expectation(description: "again")
        doubao.stop { _ in again.fulfill() }; wait(for: [again], timeout: 2)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(WindowsDoubao(version: nil, open: { .cannotLoad(126) }, send: { _, _ in 0 }).state(), .failure(.cannotLoad(126)))
    }

    func testTheInstalledVersionIsTheNewestWithTheLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("doubao-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for (version, library) in [("v1.1.1.13", true), ("v1.1.3.7", true), ("v1.10.0.1", false), ("v1.2.0.0", true)] {
            let folder = root.appendingPathComponent("DoubaoIME/versions/" + version)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if library { try Data().write(to: folder.appendingPathComponent("rpc.dll")) }
        }
        XCTAssertEqual(WindowsDoubao.installed(programFiles: root.path)?.version, "v1.2.0.0")
        XCTAssertNil(WindowsDoubao.installed(programFiles: root.appendingPathComponent("none").path))
    }
}

/// On the machine (DS_DOUBAO_LIVE=1): what the installed Doubao answers when asked its state. Only the state is asked;
/// nothing starts.
final class WindowsDoubaoLiveTests: XCTestCase {
    func testTheInstalledDoubaoAnswersItsState() throws {
        guard ProcessInfo.processInfo.environment["DS_DOUBAO_LIVE"] == "1" else { throw XCTSkip("DS_DOUBAO_LIVE=1") }
        let doubao = try XCTUnwrap(WindowsDoubao())
        let state = doubao.state()
        print("Doubao \(doubao.version ?? "?"): \(state)")
        if case .failure(let failure) = state { XCTFail("\(failure)") }
    }
}
