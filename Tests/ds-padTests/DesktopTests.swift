import XCTest
import CoreGraphics
@testable import DSTesting
@testable import ds_pad

/// The CGEvents of the dictation key; the rules of the desktop are in DSRuntimeTests.
final class DesktopTests: XCTestCase {
    func testVoiceKeyOutputUsesFnFlagsAndKeepsEditedKeyUntilRelease() throws {
        let fnPlan=ConfigFixture.value(#""macros":{"dictation":{"mode":"hold","keyCodes":[63]}}"#).macros["dictation"]!
        let fn=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:fnPlan,pressed:true,source:nil))
        XCTAssertEqual(fn.type,.flagsChanged)
        XCTAssertEqual(fn.getIntegerValueField(.keyboardEventKeycode),63)
        XCTAssertTrue(fn.flags.contains(.maskSecondaryFn))
        let fnUp=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:fnPlan,pressed:false,source:nil))
        XCTAssertEqual(fnUp.type,.flagsChanged);XCTAssertFalse(fnUp.flags.contains(.maskSecondaryFn))
        let edited=ConfigFixture.value(#""macros":{"dictation":{"mode":"hold","keyCodes":[0]}}"#).macros["dictation"]!
        let key=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:edited,pressed:true,source:nil))
        XCTAssertEqual(key.type,.keyDown);XCTAssertEqual(key.getIntegerValueField(.keyboardEventKeycode),0)
        XCTAssertEqual(key.flags,[])
        let keyUp=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:edited,pressed:false,source:nil))
        XCTAssertEqual(keyUp.type,.keyUp);XCTAssertEqual(keyUp.flags,[])
        var current:Configuration.KeyPlan?=edited
        var posted:[(UInt16,Bool)]=[]
        let output=Desktop.VoiceKeyOutput(plan:{current},post:{plan,pressed in posted.append((plan.code,pressed))})
        try output.send(true)
        current=nil
        try output.send(false)
        XCTAssertEqual(posted.map {Int($0.0)},[0,0])
        XCTAssertEqual(posted.map {$0.1},[true,false])
        current=fnPlan
        try output.send(true)
        XCTAssertEqual(posted.last?.0,63)
    }
    func testVoiceKeyOutputHoldsRightCommandAsModifier() throws {
        let plan=ConfigFixture.value(#""macros":{"dictation":{"mode":"hold","keyCodes":[54]}}"#).macros["dictation"]!
        let down=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:plan,pressed:true,source:nil))
        XCTAssertEqual(down.type,.flagsChanged)
        XCTAssertEqual(down.getIntegerValueField(.keyboardEventKeycode),54)
        XCTAssertTrue(down.flags.contains(.maskCommand))
        XCTAssertFalse(down.flags.contains(.maskSecondaryFn))
        let up=try XCTUnwrap(Desktop.VoiceKeyOutput.event(plan:plan,pressed:false,source:nil))
        XCTAssertEqual(up.type,.flagsChanged)
        XCTAssertEqual(up.getIntegerValueField(.keyboardEventKeycode),54)
        XCTAssertEqual(up.flags,[])
    }
}
