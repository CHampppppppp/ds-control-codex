import XCTest
@testable import DSRuntime

final class VoiceLoudnessTests: XCTestCase {
    /// Quiet stays dark, a voice lights up, a hum below the band of speech does not.
    func testOnlyAVoiceAboveTheRoomsNoiseCounts() {
        func play(_ loudness: VoiceLoudness, _ frequency: Float, _ size: Float, seconds: Float) {
            let samples = (0..<Int(seconds * 48_000)).map { size * sin(2 * .pi * frequency * Float($0) / 48_000) }
            samples.withUnsafeBufferPointer(loudness.take)
        }
        let loudness = VoiceLoudness()
        play(loudness, 1000, 0.0005, seconds: 0.5)
        XCTAssertLessThan(loudness.level, 0.05)
        play(loudness, 1000, 0.1, seconds: 0.1)
        XCTAssertGreaterThan(loudness.level, 0.9)
        loudness.reset()
        XCTAssertEqual(loudness.level, 0)
        play(loudness, 20, 0.02, seconds: 0.3)
        XCTAssertLessThan(loudness.level, 0.2)
    }
}
