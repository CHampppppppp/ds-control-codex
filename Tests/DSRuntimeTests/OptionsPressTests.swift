import XCTest
@testable import DSRuntime

final class OptionsPressTests: XCTestCase {
    func testThresholdAndReleaseChooseExactlyOneIntent() {
        for threshold in [0.2, 0.4, 1.5] {
            for elapsed in [threshold.nextDown, threshold, threshold.nextUp] {
                for held in [false, true] {
                    var p=OptionsPress(threshold:threshold)
                    let id=UUID()
                    XCTAssertNil(p.step(pressed:true,identity:id,at:0))
                    let result=p.step(pressed:held,identity:id,at:elapsed)
                    XCTAssertEqual(result?.kind,elapsed >= threshold ? .long : held ? nil : .short)
                    XCTAssertEqual(result?.id,result == nil ? nil:id)
                    if elapsed < threshold && held {
                        XCTAssertEqual(p.step(pressed:true,identity:id,at:threshold)?.kind,.long)
                    }
                    XCTAssertNil(p.step(pressed:held,identity:id,at:2))
                    XCTAssertNil(p.step(pressed:false,identity:id,at:3))
                }
            }
        }
    }
    func testCancellationAtThresholdAndBlockedRecovery() {
        for allowed in [false,true] {
            var p=OptionsPress(threshold:0.4)
            let old=UUID(),next=UUID()
            _=p.step(pressed:true,identity:old,at:0)
            XCTAssertNil(p.step(pressed:true,allowed:allowed,cancel:true,identity:old,at:0.4))
            XCTAssertFalse(p.owns(old));XCTAssertNil(p.pending)
            XCTAssertNil(p.step(pressed:true,identity:next,at:1))
            XCTAssertNil(p.step(pressed:false,identity:next,at:2))
            XCTAssertNil(p.step(pressed:true,identity:next,at:3))
            XCTAssertEqual(p.step(pressed:false,identity:next,at:3.1)?.kind,.short)
        }
    }
    func testBlockedInstallInvalidTimeAndRepeatedGestures() {
        for invalid in [Double.nan, .infinity, -.infinity, -1] {
            var p=OptionsPress(threshold:0.4)
            let id=UUID()
            _=p.step(pressed:true,identity:id,at:0)
            XCTAssertNil(p.step(pressed:true,identity:id,at:invalid))
            XCTAssertFalse(p.owns(id));XCTAssertNil(p.pending)
            XCTAssertNil(p.step(pressed:true,identity:id,at:1))
            XCTAssertNil(p.step(pressed:false,identity:id,at:2))
            XCTAssertNil(p.step(pressed:true,identity:id,at:3))
            XCTAssertEqual(p.step(pressed:false,identity:id,at:3.1)?.kind,.short)
        }
        var p=OptionsPress(threshold:0.4)
        p.cancel(pressed:true)
        XCTAssertNil(p.step(pressed:true,identity:UUID(),at:0))
        XCTAssertNil(p.step(pressed:false,identity:UUID(),at:1))
        for (index,hold) in [0.1,0.1,0.4,0.1].enumerated() {
            let id=UUID(),start=Double(index)*2+2
            XCTAssertNil(p.step(pressed:true,identity:id,at:start))
            XCTAssertEqual(p.pending?.id,id)
            XCTAssertEqual(p.pending?.deadline,start+0.4)
            XCTAssertEqual(p.step(pressed:false,identity:id,at:start+hold)?.kind,hold<0.4 ? .short:.long)
        }
    }
}
