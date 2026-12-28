import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// AIDA: its page and the controller, moving it, its lights. What it does with a real Agent process
/// is in ds-padTests.
final class AidaTests: XCTestCase {
    private var folder: URL!, window: FakeAidaWindow!
    private var threads: [String?] = [], texts: [String] = [], clipboard: String?, finished: [String] = [], cues: [String] = []
    private var agents: [String] = [], chosen: [AidaSettings.Options] = []
    private let local = LocalStore()
    override func setUpWithError() throws { folder = try ConfigFixture.directory(); window = FakeAidaWindow() }

    private func flow() -> AidaFlow {
        let flow = AidaFlow(folder: folder, port: .init(
            agents: { ["claude", "codex"] },
            launch: { [unowned self] agent, text, _, thread, options in
                agents.append(agent); chosen.append(options)
                texts.append(text); threads.append(thread)
                return .init(executable: "", arguments: [], environment: [:])
            },
            start: { _, _, _, _ in .init {} },
            front: { "Terminal" }, clipboard: { [unowned self] in clipboard = $0 }, finished: { [unowned self] in finished.append($0) },
            shell: { "#ffffff" }, cue: { [unowned self] in cues.append($0) },
            pad: { "asked \($1["cue"] ?? $0)" }), surface: window, local: local)
        say(flow, "ready")
        say(flow, "agent", "codex")
        return flow
    }
    private func say(_ flow: AidaFlow, _ type: String, _ text: String = "") { flow.receive(["type": type, "text": text]) { _, error in XCTAssertNil(error) } }

    /// Its page takes the controller once it says so, while the window is in view with the keyboard in it; a name being written leaves it ✕ and ○.
    func testThePageHasTheControllerWhileItsWindowHasTheKeyboard() {
        let chat = flow()
        func page(_ type: String, _ payload: [String: Any]) -> String? { var why: String?; chat.receive(["type": type, "payload": payload]) { why = $1 }; return why }
        chat.toggle(); XCTAssertEqual(chat.reach, .away)
        XCTAssertNil(page("padReady", ["ready": true])); XCTAssertEqual(chat.reach, .page)
        XCTAssertNil(page("padFocus", ["kind": "edit"])); XCTAssertEqual(chat.reach, .edit)
        XCTAssertNil(page("padFocus", ["kind": "other"])); XCTAssertEqual(chat.reach, .page)
        XCTAssertEqual(page("padCue", ["cue": "detent", "pan": 0]), "asked detent"); XCTAssertNotNil(page("padCue", ["cue": "detent"]))
        chat.pad(.key(.init(key: .down, repeats: false))); XCTAssertEqual(window.pad, ["pad"])
        window.keyboard = false; XCTAssertEqual(chat.reach, .away); window.keyboard = true
        chat.toggle(); XCTAssertEqual(chat.reach, .away)
        chat.toggle(); XCTAssertEqual(chat.reach, .page); chat.reloaded(); XCTAssertEqual(chat.reach, .away)
    }

    /// L2 and the right stick move the chat, and nothing scrolls until the stick is back; pushed before L2, the stick goes on as it was.
    func testL2AndTheRightStickMoveIt() {
        func pad(_ l2: Float, _ x: Float) -> DesktopInput.Snapshot { .init(l2: l2, rightX: x) }
        var drag = AidaDrag(), seen: [AidaDrag.Event?] = [], left: [Float] = []
        func feed(_ l2: Float, _ x: Float, open: Bool = true, at now: Double) { var input = pad(l2, x); seen.append(drag.receive(&input, open: open, at: now)); left.append(input.rightX) }
        feed(0, 1, at: 0); feed(1, 1, at: 0.01); feed(1, 0, at: 0.02)        // scrolling when L2 came down
        feed(1, 1, at: 0.03); feed(1, 1, at: 0.04); feed(0, 1, at: 0.05); feed(0, 1, at: 0.06); feed(0, 0, at: 0.07); feed(0, 1, at: 0.08)
        XCTAssertEqual(seen.map { $0 == nil }, [true, true, true, false, false, false, true, true, true]); XCTAssertEqual(seen[3], .move(x: 1, y: 0, dt: 0)); XCTAssertEqual(seen[5], .end)
        XCTAssertEqual(left, [1, 1, 0, 0, 0, 0, 0, 0, 1])
        seen = []; feed(1, 0, open: false, at: 1); feed(1, 1, open: false, at: 1.01); XCTAssertEqual(seen, [nil, nil]); XCTAssertEqual(left.last, 1)

        let chat = flow()
        chat.drag(.move(x: 1, y: 0, dt: 0.05)); XCTAssertEqual(window.at, .zero)
        chat.toggle(); cues = []
        for dt in [0, 0.04, 0.04, 0.04] { chat.drag(.move(x: 1, y: 0, dt: dt)) }
        chat.drag(.end); XCTAssertEqual(cues, ["aida-move", "aida-edge"]); XCTAssertEqual(window.places, [CGPoint(x: 100, y: 0)])
    }

    /// Up by its height at the top of the leap, and past the edge when it says so.
    func testTheWayOut() {
        typealias Exit = AidaExit
        XCTAssertEqual(Exit.up(Exit.jump), 0); XCTAssertEqual(Exit.up(Exit.jump + Exit.rise), Exit.height, accuracy: 1e-6)
        XCTAssertEqual(Exit.up(Exit.time(toFall: 450)), -450, accuracy: 1e-6)
    }

    /// Each mood has its own light; an end wears the user's own notice colour and goes out; the voice and "off" come first.
    func testTheLightOfEachMood() {
        var settings = Configuration.Light(); settings.brightness = 0.5
        let red = LightRGB(1, 0, 0)
        XCTAssertEqual(AidaLight.frame(.failed, for: 0.05, settings: settings)?.rgb, LightRGB(0.5, 0, 0))
        XCTAssertLessThan(AidaLight.frame(.failed, for: 0.16, settings: settings)!.rgb.r, 0.05)
        XCTAssertEqual(AidaLight.frame(.done, for: 0.05, settings: Configuration.Light())?.rgb, LightRGB(0.48, 0.88, 0.29))
        XCTAssertNil(AidaLight.frame(.failed, for: AidaLight.failedFor, settings: settings)); XCTAssertNil(AidaLight.frame(.done, for: AidaLight.doneFor, settings: settings))
        for mood in [AidaMood.thinking, .writing, .acting] { XCTAssertNotNil(AidaLight.frame(mood, for: 600, settings: settings)) }
        let kept = LightFeedback.environment; defer { LightFeedback.environment = kept; AidaLight.shared.mood = nil }
        LightFeedback.environment = .init(settings: { Configuration.Light() }, theme: { nil })
        var light = LightFeedback(); light.update(.init(), at: 0)
        let now = AidaLight.shared.clock(); AidaLight.shared.mood = nil; AidaLight.shared.mood = .failed
        XCTAssertEqual(light.rgb(at: now + 0.05), red); XCTAssertEqual(AidaLight.shared.body(settings: Configuration.Light()), red)
        XCTAssertNotEqual(light.rgb(at: now + 0.05, listening: true), red); XCTAssertNotEqual(light.rgb(at: now + 0.05, agent: .done), red)
        AidaLight.shared.shown(red, listening: true, at: now); XCTAssertTrue(AidaLight.shared.listening)
        AidaLight.shared.shown(red, listening: true, at: now - 1); XCTAssertFalse(AidaLight.shared.listening)
        light.update(.init(enabled: false, sticksEnabled: true, layer: .disabled), at: now); XCTAssertNotEqual(light.rgb(at: now + 0.05), red)
    }
}
