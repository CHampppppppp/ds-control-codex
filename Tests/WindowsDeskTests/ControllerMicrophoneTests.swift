import XCTest
@testable import WindowsDesk

final class ControllerMicrophoneTests: XCTestCase {
    func testTheControllersSoundReachesARecorderAtItsRate() throws {
        let hub = ControllerMicrophone()
        hub.inUse = { true }
        var got: [Int16] = []
        let feed = hub.feed(rate: 24_000) { got += $0 }
        XCTAssertTrue(feed is ControllerMicrophone.Feed)
        let region = hub.region, started = region.begin()
        try feed.start()
        let pcm: [Float] = [0.5, 0.5, -0.25, -0.75, 1.5, 1.5]
        pcm.withUnsafeBufferPointer { region.write($0.baseAddress!, UInt32($0.count)) }
        XCTAssertGreaterThan(region.pulled(), started, "the capture sees the sound taken")
        XCTAssertEqual(got, [16383, -16383, 32767])
        XCTAssertTrue(feed.running)
        hub.inUse = { false }
        XCTAssertFalse(feed.running, "the controller left Bluetooth: the recording ends as when a microphone goes")
        feed.stop()
        pcm.withUnsafeBufferPointer { region.write($0.baseAddress!, UInt32($0.count)) }
        XCTAssertEqual(got.count, 3)
        XCTAssertFalse(hub.feed(rate: 24_000) { _ in } is ControllerMicrophone.Feed, "otherwise the system's microphone")
    }
}
