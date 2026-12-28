import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

/// Design 4.2 (2026-11-19): DS Control holds the controller seized everywhere except while a game is in front.
final class HandBackTests: XCTestCase {
    func testGamesAreRecognisedAndTheListDecidesFirst() {
        let arcade=HandBack.App(bundleID:"com.example.arcade",category:"public.app-category.puzzle-games",executable:nil)
        let steamGame=HandBack.App(bundleID:nil,category:nil,executable:"/Users/x/Library/Application Support/Steam/steamapps/common/Game/Game.app/Contents/MacOS/Game")
        let steam=HandBack.App(bundleID:HandBack.steam,category:nil,executable:nil)
        let editor=HandBack.App(bundleID:"com.example.editor",category:"public.app-category.developer-tools",executable:"/Applications/Editor.app/Contents/MacOS/Editor")
        for app in [arcade,steamGame,steam] { XCTAssertTrue(HandBack.wanted(app,list:[:])) }
        XCTAssertFalse(HandBack.wanted(editor,list:[:])); XCTAssertFalse(HandBack.wanted(nil,list:[:]))
        XCTAssertTrue(HandBack.wanted(editor,list:["com.example.editor":true]))
        XCTAssertFalse(HandBack.wanted(arcade,list:["com.example.arcade":false]))
    }
    func testListRoundTripsThroughTheConfiguration() throws {
        let config=ConfigFixture.value(#""handBack":{"com.example.game":true,"com.example.tool":false}"#)
        XCTAssertEqual(config.handBack,["com.example.game":true,"com.example.tool":false])
        let again=try Configuration.validated(config.encoded(differencesOnly:true))
        XCTAssertEqual(again.handBack,config.handBack)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"handBack":{"com.example.game":1}}"#).diagnostics.isEmpty)
    }

    /// A game in front gets the controller: DS Control stops mapping until another app is in front. A held
    /// dictation delays the hand-back.
    func testFrontGameGetsTheControllerAndLeavingTakesItBack() {
        let fixture=BluetoothFixture(),rig=fixture.rig,pad=fixture.pad
        defer {rig.close()}
        var front:HandBack.App?=HandBack.App(bundleID:"com.example.editor",category:nil,executable:nil)
        rig.runtime.frontAppDetails={front}
        fixture.connect();XCTAssertEqual(rig.runtime.connectionState,"connected")
        deliverPress(pad.touchpadButton,1);rig.clock.advance(0.8);XCTAssertTrue(rig.voice.busy)
        front=HandBack.App(bundleID:"com.example.game",category:"public.app-category.games",executable:nil)
        rig.runtime.frontAppChanged("com.example.game");rig.clock.advance(0.5)
        XCTAssertFalse(rig.runtime.handedBack,"not while dictating")
        deliverPress(pad.touchpadButton,0);rig.clock.advance(0.6)
        XCTAssertTrue(rig.runtime.handedBack);XCTAssertEqual(rig.runtime.connectionState,"handedBack")
        rig.events=[];pad.batch {pad.buttonA.setValue(1)};rig.clock.advance(0.1);pad.batch {pad.buttonA.setValue(0)};rig.clock.advance(0.1)
        XCTAssertTrue(rig.events.isEmpty,"the game has the controller; DS Control posts nothing")
        front=HandBack.App(bundleID:"com.example.editor",category:nil,executable:nil)
        rig.runtime.frontAppChanged("com.example.editor");rig.clock.advance(0.1)
        XCTAssertFalse(rig.runtime.handedBack);XCTAssertEqual(rig.hardware.seized,[true,false,true],"released for the game, seized again after")
        XCTAssertEqual(rig.runtime.connectionState,"connected")
    }
}
