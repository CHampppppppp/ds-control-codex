import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// CFG-LIGHT: the `light` block's states, order, agent choices, app colors, player and microphone lights, and the preview.
final class LightConfigurationTests: XCTestCase {
    typealias RGB = LightFeedback.RGB
    private var saved = LightFeedback.environment, indicators = LightFeedback.indicators
    override func setUp() { indicators = LightFeedback.indicators; LightFeedback.indicators = { Desk.output.stageIndicators(player: $0, mic: $1) }; saved = LightFeedback.environment; quiet() }
    override func tearDown() { LightFeedback.environment = saved; LightFeedback.indicators = indicators; LightPreview.shared.clear(); Desk.output.clear() }

    /// No battery, no remote link, no front app, no reminder: only the desktop state decides.
    private func quiet(_ settings: Configuration.Light = .init(), battery: (Int, Bool)? = nil, forwarding: Bool = false,
                       app: String? = nil, reminder: String? = nil) {
        LightFeedback.environment = .init(settings: { settings }, battery: { battery.map { (level: $0.0, charging: $0.1) } },
                                     forwarding: { forwarding }, app: { app }, reminderLight: { reminder })
    }
    private func light(_ json: String) throws -> Configuration.Light {
        try Configuration.validated(Data("{\"schemaVersion\":1,\"light\":".utf8 + Data(json.utf8) + Data("}".utf8))).light
    }
    private func input(enabled: Bool = true, sticks: Bool = true, listening: Bool = false, agent: AgentKind? = nil,
                       lowBattery: Bool = false, forwarding: Bool = false) -> LightBarState.Input {
        .init(enabled: enabled, sticksEnabled: sticks, hinted: false, listening: listening, level: nil, reactive: true,
              breathe: false, agent: agent, lowBattery: lowBattery, forwarding: forwarding)
    }
    private func assertRGB(_ got: RGB, _ want: RGB, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(got.r, want.r, accuracy: 1e-5, message, file: file, line: line)
        XCTAssertEqual(got.g, want.g, accuracy: 1e-5, message, file: file, line: line)
        XCTAssertEqual(got.b, want.b, accuracy: 1e-5, message, file: file, line: line)
    }

    // MARK: Defaults unchanged (rule 2)

    func testTheNewStatesChangeNothingByDefault() {
        let table = Names.table, settings = Configuration.Light()
        for enabled in [false, true] { for sticks in [false, true] { for listening in [false, true] {
            for agent in [nil] + AgentKind.allCases { for now in [0.0, 0.7, 2.2] {
                let plain = input(enabled: enabled, sticks: sticks, listening: listening, agent: agent)
                for (low, remote) in [(true, false), (false, true), (true, true)] {
                    var other = plain; other.lowBattery = low; other.forwarding = remote
                    XCTAssertEqual(table.frame(other, at: now, settings: settings).rgb, table.frame(plain, at: now, settings: settings).rgb)
                }
            } }
        } } }
        XCTAssertEqual(settings.order(table), ["off", "listening-voice", "macro-hint", "agent-error", "agent-approval", "agent-done",
                                               "listening", "low-battery", "forwarding", "sticks-locked", "normal"])
    }
    func testDefaultFileWritesNothingNewAndReportsKeepTheirBytes() throws {
        let written = try JSONSerialization.jsonObject(with: Configuration.builtIn.encoded(differencesOnly: true)) as? [String: Any]
        XCTAssertNil(written?["light"])
        // Player and microphone lights stay unwritten while off (the default): the bar's report is byte for byte as before.
        let r = ConnectionRig(); defer { r.close() }; r.connect()
        _ = LightFeedback().rgb(at: 0, listening: true)
        _ = Desk.output.setLightbar(r: 1, g: 2, b: 3)
        let report = r.hardware.reports.last!.1
        XCTAssertEqual(report[2], 0x04); XCTAssertEqual(report[9], 0); XCTAssertEqual(report[44], 0)
    }

    // MARK: The table is configurable (rules 3, 4)

    func testAStateLookColorEffectAndBrightness() throws {
        let settings = try light(##"{"brightness":0.5,"states":{"normal":{"color":"#ff0000","effect":"blink","period":2,"min":0,"max":1,"duty":0.25}}}"##)
        let on = Names.table.frame(input(), at: 0.1, settings: settings), off = Names.table.frame(input(), at: 1, settings: settings)
        assertRGB(on.rgb, RGB(0.5, 0, 0)); assertRGB(off.rgb, RGB(0, 0, 0))
        XCTAssertEqual(on.effect, .blink)
        // The rest keeps its shipped look.
        assertRGB(Names.table.frame(input(enabled: false), at: 0, settings: settings).rgb, RGB(0.5, 0.225, 0))
    }
    func testThePriorityListDecides() throws {
        let shipped = Configuration.Light().order(Names.table)
        var order = shipped.filter { $0 != "sticks-locked" }; order.insert("sticks-locked", at: 0)
        let json = try String(data: JSONSerialization.data(withJSONObject: order), encoding: .utf8)!
        let settings = try light("{\"priority\":" + json + "}")
        // Sticks locked now beats total-off's orange.
        assertRGB(Names.table.frame(input(enabled: false, sticks: false), at: 0, settings: settings).rgb, RGB(0.55, 0, 1))
        assertRGB(Names.table.frame(input(enabled: false, sticks: false), at: 0, settings: .init()).rgb, RGB(1, 0.45, 0))
    }
    func testEachAppHasItsOwnNormalColor() throws {
        let settings = try light(##"{"apps":{"com.apple.Safari":{"normal":"#00ff00"}}}"##)
        let breathingOff = input()
        assertRGB(Names.table.frame(breathingOff, at: 0, settings: settings, app: "com.apple.Safari").rgb, RGB(0, 1, 0))
        assertRGB(Names.table.frame(breathingOff, at: 0, settings: settings, app: "com.apple.mail").rgb, RGB(0, 0.3, 1))
        // Only normal: the lock's purple still wins.
        assertRGB(Names.table.frame(input(sticks: false), at: 0, settings: settings, app: "com.apple.Safari").rgb, RGB(0.55, 0, 1))
        // Through Feedback, the front app is read from the environment.
        quiet(settings, app: "com.apple.Safari")
        var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: 0)
        assertRGB(f.rgb(at: 0, breathe: false), RGB(0, 1, 0))
    }
    func testAgentNoticesPickTheirStateFromTheTable() throws {
        let settings = try light(##"{"agent":{"done":"agent-error"},"states":{"agent-error":{"color":"#0000ff"}}}"##)
        assertRGB(Names.table.frame(input(agent: .done), at: 0, settings: settings).rgb, RGB(0, 0, 1))
        assertRGB(Names.table.frame(input(agent: .approval), at: 0, settings: settings).rgb, RGB(1, 1, 0))
        XCTAssertEqual(settings.look("agent-done").color, RGB(0, 0, 1))
    }
    func testNewStatesShowOnceGivenALook() throws {
        let settings = try light(##"{"lowBatteryPercent":15,"states":{"low-battery":{"color":"#ff0000","effect":"solid"},"forwarding":{"color":"#ffffff","effect":"solid"}}}"##)
        quiet(settings, battery: (15, false))
        var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: 0)
        assertRGB(f.rgb(at: 0), RGB(1, 0, 0))
        quiet(settings, battery: (15, true)); assertRGB(f.rgb(at: 0, breathe: false), RGB(0, 0.3, 1))
        quiet(settings, battery: (16, false)); assertRGB(f.rgb(at: 0, breathe: false), RGB(0, 0.3, 1))
        quiet(settings, forwarding: true); assertRGB(f.rgb(at: 0), RGB(1, 1, 1))
        // A reminder's light state shows while it plays.
        quiet(.init(), reminder: "agent-done"); assertRGB(f.rgb(at: 0), RGB(0, 1, 0))
    }
    func testMacroHintDurationIsConfigurable() throws {
        quiet(try light(##"{"states":{"macro-hint":{"duration":1.5}}}"##))
        var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .macro), transition: .macro, at: 10)
        XCTAssertTrue(f.hasHint(at: 11.4)); XCTAssertFalse(f.hasHint(at: 11.5))
    }

    // MARK: Strict reading

    func testRejectsAtThePath() {
        let cases: [(String, String)] = [
            (##"{"states":{"nope":{}}}"##, "light.states.nope"),
            (##"{"states":{"normal":{"color":"blue"}}}"##, "light.states.normal.color"),
            (##"{"states":{"normal":{"effect":"strobe"}}}"##, "light.states.normal.effect"),
            (##"{"states":{"normal":{"period":0}}}"##, "light.states.normal.period"),
            (##"{"states":{"normal":{"min":0.9,"max":0.5}}}"##, "light.states.normal.min"),
            (##"{"states":{"normal":{"duration":1}}}"##, "light.states.normal.duration"),
            (##"{"states":{"normal":{"player":"0101"}}}"##, "light.states.normal.player"),
            (##"{"states":{"normal":{"glow":1}}}"##, "light.states.normal.glow"),
            (##"{"priority":["normal","normal"]}"##, "light.priority"),
            (##"{"priority":["normal"]}"##, "light.priority"),
            (##"{"agent":{"done":"purple"}}"##, "light.agent.done"),
            (##"{"apps":{"com.x":{"normal":"#12345"}}}"##, "light.apps.com.x.normal"),
            (##"{"micLED":"blink"}"##, "light.micLED"),
            (##"{"brightness":0}"##, "light.brightness"),
        ]
        for (json, path) in cases {
            XCTAssertThrowsError(try light(json), json) { error in
                XCTAssertEqual((error as? Configuration.Invalid)?.field, path, json)
            }
        }
    }
    func testRoundTripAndTheShippedHexReadsBackExactly() throws {
        // The page shows normal's 0.3 blue as #004dff; saving it unchanged is no change at all.
        XCTAssertEqual(LightNames.hex(RGB(0, 0.3, 1)), "#004dff")
        XCTAssertEqual(try light(##"{"states":{"normal":{"color":"#004dff","effect":"breathe","period":4,"player":"00100"}}}"##), .init())
        let edited = try light(##"{"playerLEDs":true,"micLED":"pulse","states":{"listening":{"color":"#ff8800","player":"11011"},"macro-hint":{"duration":0.8}},"apps":{"com.a":{"normal":"#010203"}},"agent":{"error":"normal"}}"##)
        var c = Configuration.builtIn; c.light = edited
        let again = try Configuration.validated(c.encoded(differencesOnly: true))
        XCTAssertEqual(again.light, edited)
        XCTAssertEqual(edited.states["listening"]?.player, 0b11011)
        XCTAssertEqual(LightNames.pattern(0b00001), "10000")   // bit 0 is the leftmost light
    }

    // MARK: Player and microphone lights in the output report (rules 5, 6)

    func testIndicatorBytesOverUSBAndBluetoothLeaveTheRestAlone() throws {
        for transport in ["USB", "Bluetooth"] {
            let r = ConnectionRig(); defer { r.close() }; r.connect(1, transport: transport)
            func last() -> [UInt8] {
                let sent = r.hardware.reports.last!.1
                return transport == "USB" ? sent : [0x02] + Array(sent[3...64])
            }
            _ = Desk.output.apply(.wall, side: .right)
            quiet(); _ = LightFeedback().rgb(at: 0); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7)
            let before = last()
            XCTAssertEqual(before[2] & 0x11, 0, transport)
            quiet(try light(##"{"playerLEDs":true,"micLED":"on"}"##))
            var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: 0)
            _ = f.rgb(at: 0, listening: true); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7)
            let after = last()
            XCTAssertEqual(after[2], before[2] | 0x11, transport)
            XCTAssertEqual(after[9], 1, transport); XCTAssertEqual(after[44], 0b01110, transport)
            XCTAssertEqual(after[10], 0, "the real microphone mute is never touched")
            // With the player lights on, the light-out setup (39 / 42) has already gone out once and is not repeated.
            XCTAssertEqual(after[39] & 0x02, 0, transport); XCTAssertEqual(after[42], 0, transport)
            for i in 0..<63 where ![2, 9, 39, 42, 44].contains(i) { XCTAssertEqual(after[i], before[i], "\(transport) byte \(i)") }
            // Pulse, idle (mic dark), then switched off: written as dark from then on.
            quiet(try light(##"{"playerLEDs":true,"micLED":"pulse"}"##))
            _ = f.rgb(at: 0, listening: true); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7); XCTAssertEqual(last()[9], 2)
            _ = f.rgb(at: 0); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7)
            XCTAssertEqual(last()[9], 0); XCTAssertEqual(last()[44], 0b00100)
            quiet(); _ = f.rgb(at: 0); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7)
            XCTAssertEqual(last()[2] & 0x11, 0x11); XCTAssertEqual(last()[9], 0); XCTAssertEqual(last()[44], 0)
            // A new connection starts unwritten again.
            Desk.output.clear(); _ = Desk.output.setLightbar(r: 9, g: 8, b: 7)
            XCTAssertEqual(last()[2] & 0x11, 0)
            if transport == "Bluetooth" { XCTAssertEqual(r.hardware.reports.last!.1.count, 78) }
        }
    }

    /// 真机验收 2026-11-25：玩家灯打开后，正常状态（00100）中间那颗不亮。原因是每份报告都带 lightbar_setup「light out」，
    /// 手柄每次都重放开机动画的淡出，而那段动画管着中间那颗玩家灯。现在玩家灯开着时每次连接只发一次；没开时照旧。
    func testCenterPlayerLightIsNotFadedOutByARepeatedLightOutSetup() throws {
        for transport in ["USB", "Bluetooth"] {
            let r = ConnectionRig(); defer { r.close() }; r.connect(1, transport: transport)
            func last() -> [UInt8] {
                let sent = r.hardware.reports.last!.1
                return transport == "USB" ? sent : [0x02] + Array(sent[3...64])
            }
            var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: 0)
            // Player lights off (default): every report still carries the setup, exactly as before.
            quiet()
            for t in [0.0, 0.025, 0.05] {
                _ = f.rgb(at: t); _ = Desk.output.setLightbar(r: 0, g: 77, b: 255)
                XCTAssertEqual(last()[39] & 0x02, 0x02, transport); XCTAssertEqual(last()[42], 0x02, transport)
            }
            // A fresh connection with the player lights on: the first report sets up, the rest only show the pattern.
            Desk.output.clear()
            quiet(try light(##"{"playerLEDs":true}"##))
            _ = Desk.output.setLightbar(r: 0, g: 77, b: 255)
            XCTAssertEqual(last()[42], 0x02, "\(transport): the first report of a connection still turns the start-up animation off")
            for t in [0.025, 0.05, 0.075, 1, 2] {
                _ = f.rgb(at: t); _ = Desk.output.setLightbar(r: 0, g: 77, b: 255)
                XCTAssertEqual(last()[2] & 0x10, 0x10, transport); XCTAssertEqual(last()[44], 0b00100, "\(transport): normal = the middle light")
                XCTAssertEqual(last()[39] & 0x02, 0, "\(transport): no repeated light-out to fade the middle light")
                XCTAssertEqual(last()[42], 0, transport)
            }
            // Reconnecting sends the setup once more.
            Desk.output.clear(); _ = Desk.output.setLightbar(r: 0, g: 77, b: 255)
            XCTAssertEqual(last()[42], 0x02, transport)
            quiet()
        }
    }

    // MARK: Preview

    func testPreviewShowsRenewsLapsesAndNeverBeatsTotalOff() throws {
        var now = 100.0
        LightPreview.shared.clock = { now }; defer { LightPreview.shared.clock = { ProcessInfo.processInfo.systemUptime } }
        let look = try LightPreview.look(try parse(##"{"color":"#ff00ff","effect":"solid","max":0.5,"player":"11111"}"##), "look")
        LightPreview.shared.show(look)
        quiet(try light(##"{"playerLEDs":true}"##))
        var f = LightFeedback(); f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: now)
        assertRGB(f.rgb(at: now, agent: .error), RGB(0.5, 0, 0.5))
        now += 1; LightPreview.shared.show(look); now += 1.4
        assertRGB(f.rgb(at: now), RGB(0.5, 0, 0.5))
        f.update(.init(enabled: false, sticksEnabled: true, layer: .disabled), at: now)
        assertRGB(f.rgb(at: now), RGB(1, 0.45, 0))
        f.update(.init(enabled: true, sticksEnabled: true, layer: .base), at: now)
        now += 0.2   // the lease ran out
        assertRGB(f.rgb(at: now, breathe: false), RGB(0, 0.3, 1))
        XCTAssertFalse(LightPreview.shared.active(at: now))
        LightPreview.shared.show(look); Desk.output.clear()
        XCTAssertFalse(LightPreview.shared.active(at: now), "a disconnect ends the preview")
        XCTAssertThrowsError(try LightPreview.look(try parse(##"{"color":"inherit"}"##), "look"))
        XCTAssertThrowsError(try LightPreview.look(try parse(##"{"color":"#ffffff","x":1}"##), "look"))
    }
    private func parse(_ json: String) throws -> Configuration.JSON {
        var parser = try Configuration.Parser(Data(json.utf8)); return try parser.parse()
    }

    func testTheCatalogGivesThePageEveryStateAndItsShippedLook() throws {
        let rows = Configuration.Light.settings
        let states = try XCTUnwrap(rows.first { $0["path"] as? String == "light.states" })
        let defaults = try XCTUnwrap(states["defaults"] as? [[String: Any]])
        XCTAssertEqual(defaults.map { $0["name"] as? String }, Names.table.lightPriority)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(rows))
        let normal = try XCTUnwrap(defaults.last?["look"] as? [String: Any])
        XCTAssertEqual(normal["color"] as? String, "#004dff"); XCTAssertEqual(normal["effect"] as? String, "breathe")
    }
}
