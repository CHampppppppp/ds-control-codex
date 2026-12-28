import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// TASTE-605: with `light.followTheme` on, the light bar's 「正常」 wears the worn theme's 光; off, nothing changes.
final class LightFollowsThemeTests: XCTestCase {
    private var saved = LightFeedback.environment
    override func setUp() { saved = LightFeedback.environment }
    override func tearDown() { LightFeedback.environment = saved; Desk.output.clear() }

    private func input(enabled: Bool = true, sticks: Bool = true, listening: Bool = false) -> LightBarState.Input {
        .init(enabled: enabled, sticksEnabled: sticks, hinted: false, listening: listening, level: nil, reactive: true, breathe: false, agent: nil)
    }
    private func settings(_ json: String) throws -> Configuration.Light {
        try Configuration.validated(Data("{\"schemaVersion\":1,\"light\":\(json)}".utf8)).light
    }
    private let lime = LightRGB(0.83, 1, 0.16)

    func testOffTheThemeColourIsIgnored() throws {
        let plain = Configuration.Light(), table = Names.table
        for enabled in [false, true] { for sticks in [false, true] { for listening in [false, true] { for now in [0.0, 1.3] {
            let state = input(enabled: enabled, sticks: sticks, listening: listening)
            XCTAssertEqual(table.frame(state, at: now, settings: plain, theme: lime), table.frame(state, at: now, settings: plain))
        }}}}
        // Through the light loop: the environment's theme is not even asked for while the switch is off.
        var asked = false
        LightFeedback.environment = .init(settings: { plain }, battery: { nil }, forwarding: { false }, app: { nil },
                                     theme: { asked = true; return self.lime }, reminderLight: { nil })
        var feedback = LightFeedback()
        feedback.update(.init(), at: 0)
        _ = feedback.rgb(at: 0)
        XCTAssertFalse(asked)
    }

    func testOnNormalTakesTheThemesAcidAndFollowsItsChanges() throws {
        let on = try settings(##"{"followTheme":true,"brightness":1,"apps":{"com.google.Chrome":{"normal":"#ff0000"}}}"##)
        let table = Names.table
        var theme = lime
        LightFeedback.environment = .init(settings: { on }, battery: { nil }, forwarding: { false }, app: { "com.google.Chrome" },
                                     theme: { theme }, reminderLight: { nil })
        let frame = table.frame(input(), at: 0, settings: on, app: "com.google.Chrome", theme: theme)
        let normal = on.look("normal", in: table, app: "com.google.Chrome", theme: theme)
        XCTAssertEqual(normal.color, lime, "the theme wins over the app's colour")
        XCTAssertEqual(frame.rgb.g / max(frame.rgb.r, 1e-6), lime.g / lime.r, accuracy: 1e-4, "the bar shows the theme's hue")
        // Sticks locked keeps its purple: only 「正常」 follows.
        let locked = table.frame(input(sticks: false), at: 0, settings: on, theme: theme)
        XCTAssertEqual(locked.rgb, table.frame(input(sticks: false), at: 0, settings: Configuration.Light(), theme: theme).rgb)
        // Another theme: the next frame wears it.
        theme = LightRGB(0.1, 0.9, 1)
        XCTAssertEqual(on.look("normal", in: table, theme: LightFeedback.environment.theme()).color, theme)
    }
}
