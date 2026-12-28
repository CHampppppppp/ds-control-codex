// Sound and picture files that are not plain WAV and PNG, through what Windows brings.
import CWinShim
import Foundation

public enum WindowsMedia {
    public struct Clip { public var rate: Double, channels: Int, samples: [Float] }   // interleaved
    public struct Failure: LocalizedError { public let code: Int32; public var errorDescription: String? { "0x" + String(UInt32(bitPattern: code), radix: 16) } }

    /// The whole file, at its own rate and with its own channels, or as mono at `rate`. nil when it cannot be read.
    public static func read(_ file: URL, mono rate: Int? = nil) -> Clip? {
        var clip = Clip(rate: 0, channels: 0, samples: [])
        let code = withUnsafeMutablePointer(to: &clip) { clip in
            ds5_media_read(path(file), UInt32(rate ?? 0), rate == nil ? 0 : 1, { context, rate, channels in
                let clip = context!.assumingMemoryBound(to: Clip.self)
                clip.pointee.rate = Double(rate); clip.pointee.channels = Int(channels)
            }, { context, samples, count in
                context!.assumingMemoryBound(to: Clip.self).pointee.samples.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(count)))
            }, clip)
        }
        return code == 0 && clip.rate > 0 && clip.channels > 0 && !clip.samples.isEmpty ? clip : nil
    }

    /// Writes `wav` as an m4a next to it. Any thread; takes about a second for a long recording.
    public static func m4a(_ wav: URL, _ m4a: URL) throws {
        try? FileManager.default.removeItem(at: m4a)
        let code = ds5_media_m4a(path(wav), path(m4a))
        guard code == 0 else { try? FileManager.default.removeItem(at: m4a); throw Failure(code: code) }
    }

    /// A picture in a format this Windows reads, as PNG; nil for one it does not.
    public static func png(_ picture: Data) -> Data? {
        var made = Data()
        let code = picture.withUnsafeBytes { bytes in
            withUnsafeMutablePointer(to: &made) { made in
                ds5_picture_png(bytes.bindMemory(to: UInt8.self).baseAddress, UInt32(clamping: bytes.count), { context, bytes, count in
                    context!.assumingMemoryBound(to: Data.self).pointee = Data(bytes: bytes!, count: Int(count))
                }, made)
            }
        }
        return code == 0 && !made.isEmpty ? made : nil
    }

    private static func path(_ file: URL) -> [UInt16] { wide(file.path.replacingOccurrences(of: "/", with: "\\")) }
}
