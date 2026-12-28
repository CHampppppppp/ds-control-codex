import XCTest
@testable import DSRuntime

final class TouchpadPressTests:XCTestCase {
    func testDeadlineBoundaryAndStartAcknowledgement() {
        for threshold in [0.15,0.3,0.5,1.5] {
            let deadline=100+threshold
            for releasedAt in [deadline.nextDown,deadline,deadline.nextUp] {
                var press=TouchpadPress(threshold:threshold);let id=UUID()
                XCTAssertEqual(press.step(pressed:true,identity:id,at:100),[])
                let actions=press.step(pressed:false,identity:UUID(),at:releasedAt)
                if releasedAt < deadline {XCTAssertEqual(actions,[.space(id)])}
                else {
                    XCTAssertEqual(actions,[.start(id)])
                    XCTAssertEqual(press.acknowledgeStart(id,success:true),[.stop(id)])
                }
                XCTAssertEqual(press.step(pressed:false,identity:UUID(),at:deadline+1),[])
            }
        }
    }
    func testCancelWinsEqualityAndOldIdentityNeverAffectsNewPress() {
        for pressed in [true,false] {
            var p=TouchpadPress(threshold:0.3);let old=UUID(),fresh=UUID()
            _=p.step(pressed:true,identity:old,at:0)
            XCTAssertEqual(p.step(pressed:pressed,allowed:false,identity:UUID(),at:0.3),[])
            XCTAssertFalse(p.owns(old))
            _=p.step(pressed:false,identity:UUID(),at:0.4)
            _=p.step(pressed:true,identity:fresh,at:0.5)
            XCTAssertEqual(p.deadline(old,pressed:true,allowed:true,at:10),[])
            XCTAssertEqual(p.step(pressed:false,identity:UUID(),at:0.6),[.space(fresh)])
        }
    }
    func testStartingCanBeRevokedButCommittedLongPressStillStops() {
        for success in [true,false] {
            var p=TouchpadPress(threshold:0.3);let id=UUID()
            _=p.step(pressed:true,identity:id,at:0)
            XCTAssertEqual(p.deadline(id,pressed:true,allowed:true,at:0.3),[.start(id)])
            XCTAssertEqual(p.acknowledgeStart(id,success:success),[])
            XCTAssertEqual(p.step(pressed:false,allowed:false,identity:UUID(),at:0.4),success ? [.stop(id)]:[])
        }
        var p=TouchpadPress(threshold:0.3);let id=UUID()
        _=p.step(pressed:true,identity:id,at:0)
        _=p.step(pressed:true,identity:UUID(),at:0.3)
        p.cancel(pressed:true)
        XCTAssertEqual(p.acknowledgeStart(id,success:true),[])
        XCTAssertFalse(p.owns(id))
        XCTAssertEqual(p.step(pressed:true,identity:UUID(),at:1),[])
    }
    func testRepeatedGesturesAndInvalidTimeRequireRelease() {
        var p=TouchpadPress(threshold:0.3)
        for i in 0..<100 {
            let id=UUID(),now=Double(i)
            _=p.step(pressed:true,identity:id,at:now)
            XCTAssertEqual(p.step(pressed:false,identity:UUID(),at:now+0.1),[.space(id)])
        }
        for bad in [Double.nan,Double.infinity,-1] {
            var p=TouchpadPress(threshold:0.3);let id=UUID()
            _=p.step(pressed:true,identity:id,at:10)
            XCTAssertEqual(p.step(pressed:true,identity:UUID(),at:bad),[])
            XCTAssertFalse(p.owns(id))
            XCTAssertEqual(p.step(pressed:true,identity:UUID(),at:11),[])
        }
    }
}
