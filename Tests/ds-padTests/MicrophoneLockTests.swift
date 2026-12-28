import CoreAudio
import XCTest
@testable import ds_pad

final class MicrophoneLockTests: XCTestCase {
    // Design VOICE R1: the controller's microphone first, else the chosen device, else leave the system alone.
    func testTargetPrefersTheControllerThenTheChosenDevice() {
        let mac = MicrophoneLock.Device(id: 1, uid: "mac", name: "MacBook Pro Microphone")
        let pods = MicrophoneLock.Device(id: 2, uid: "pods", name: "AirPods Pro")
        let pad = MicrophoneLock.Device(id: 3, uid: "pad", name: "DualSense Wireless Controller")
        XCTAssertEqual(MicrophoneLock.target([mac, pods, pad], fallback: "mac"), pad)
        XCTAssertEqual(MicrophoneLock.target([mac, pods], fallback: "mac"), mac)
        XCTAssertNil(MicrophoneLock.target([pods], fallback: "mac"))
        let wireless = MicrophoneLock.Device(id: 4, uid: MicrophoneLock.bluetoothUID, name: "DualSense Microphone")
        XCTAssertNil(MicrophoneLock.target([mac, pad], fallback: "mac", transport: .bluetooth))
        XCTAssertEqual(MicrophoneLock.target([mac, pad, wireless], fallback: "mac", transport: .bluetooth), wireless)
        XCTAssertFalse(MicrophoneLock.allowsDictation(transport: .bluetooth, defaultUID: "mac"))
        XCTAssertFalse(MicrophoneLock.allowsDictation(transport: .bluetooth, defaultUID: nil))
        XCTAssertTrue(MicrophoneLock.allowsDictation(transport: .bluetooth, defaultUID: wireless.uid))
        XCTAssertTrue(MicrophoneLock.allowsDictation(transport: .usb, defaultUID: "mac"))
    }
    /// Hardware 2026-11-19: after coreaudiod restarts it answers nobody for a minute or two. The page's status poll
    /// must not wait for it (the App spun for 35 s), and it says the audio service is busy.
    func testStatusNeverWaitsForCoreAudio() {
        let gate=DispatchSemaphore(value:0), mic=MicrophoneLock.Device(id:7,uid:MicrophoneLock.bluetoothUID,name:"DualSense Microphone")
        var clock=0.0, sets:[AudioDeviceID]=[]
        let lock=MicrophoneLock(audio:.init(devices:{ gate.wait(); return [mic] },defaultInput:{ sets.last },
                                            setDefaultInput:{ sets.append($0); return noErr },listen:{ _,_ in },now:{ clock }))
        lock.transport={ .bluetooth }
        lock.configure(enabled:true,fallback:nil)
        let started=Date()
        XCTAssertEqual(lock.status["loaded"] as? Bool,false)
        Thread.sleep(forTimeInterval:0.1);clock=2;XCTAssertEqual(lock.status["busy"] as? Bool,true)
        XCTAssertLessThan(Date().timeIntervalSince(started),0.5,"status answers at once")
        gate.signal()
        func until(_ what:String,_ ok:@escaping () -> Bool) {
            let done=expectation(description:what)
            func poll() { DispatchQueue.main.asyncAfter(deadline:.now()+0.02) { ok() ? done.fulfill():poll() } }
            poll();wait(for:[done],timeout:2)
        }
        until("answered slowly") { lock.status["loaded"] as? Bool == true }
        XCTAssertEqual(lock.status["busy"] as? Bool,true,"a slow answer keeps the notice up");XCTAssertEqual(lock.status["stuckSeconds"] as? Int,2)
        XCTAssertEqual(sets,[],"nothing is set while CoreAudio is slow")
        gate.signal();lock.configure(enabled:true,fallback:nil)
        until("answered quickly") { lock.status["busy"] as? Bool == false }
        until("moved") { sets == [7] }
        XCTAssertEqual(lock.status["current"] as? String,mic.uid,"the lock still moves the input to the controller")
    }
}
