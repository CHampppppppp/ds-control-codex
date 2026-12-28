import XCTest
@testable import PlatformWindows

final class WindowsVoiceTests: XCTestCase {
    /// Read at volume 0: nothing is heard. It speaks, and stop ends it at once.
    func testItSpeaksAndStops() {
        let voice = WindowsVoice()
        voice.volume = 0
        voice.speak("这是一段不出声的测试，用来确认能读也能停。", language: "zh-CN")
        XCTAssertTrue(voice.isSpeaking)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(voice.isSpeaking, "still reading the sentence")
        voice.stop()
        XCTAssertFalse(voice.isSpeaking)
    }
}
