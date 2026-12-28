import Foundation

/// Sound files a test makes itself, as another program would have written them.
enum FakeSound {
    /// 16-bit PCM; `sample` gives each frame, from −1 to 1, the same on every channel.
    static func wav(seconds: Double, channels: Int, rate: Int = 48_000, sample: (Int) -> Float = { Float(sin(Double($0) * 0.05)) * 0.3 }) -> Data {
        let frames = Int(seconds * Double(rate)), size = frames * channels * 2
        var data = Data()
        func put(_ value: UInt32, _ bytes: Int) { for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) } }
        data.append(Data("RIFF".utf8)); put(UInt32(36 + size), 4); data.append(Data("WAVEfmt ".utf8)); put(16, 4)
        put(1, 2); put(UInt32(channels), 2); put(UInt32(rate), 4); put(UInt32(rate * channels * 2), 4); put(UInt32(channels * 2), 2); put(16, 2)
        data.append(Data("data".utf8)); put(UInt32(size), 4)
        for frame in 0..<frames {
            let value = UInt32(bitPattern: Int32(Int16(max(-1, min(1, sample(frame))) * 32767)))
            for _ in 0..<channels { put(value, 2) }
        }
        return data
    }
}
