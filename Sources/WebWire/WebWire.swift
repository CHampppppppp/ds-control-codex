// TSK-VIMIUM: the frames between the browser extension and DS Control (browser-extension/PROTOCOL.md).
// Chrome native messaging puts a 4-byte native-order (little-endian on every Mac) length before each UTF-8 JSON
// message; the Unix socket between the native host and the app uses the same framing, so the host forwards whole
// frames unchanged. Shared by the app (`WebLink`) and the host (`ds-control-web-host`).
import DSBase
import Foundation

public enum WebWire {
    /// Chrome refuses a host message over 1 MB; the same cap holds in both directions here.
    public static let maxFrame = 1 << 20
    public static let version = 1

    public enum Failure: Error, Equatable { case tooLarge(Int), notObject }

    public static func frame(_ payload: Data) throws -> Data {
        guard payload.count <= maxFrame else { throw Failure.tooLarge(payload.count) }
        var length = UInt32(payload.count).littleEndian
        return Data(bytes: &length, count: 4) + payload
    }
    public static func frame(_ object: [String: Any]) throws -> Data {
        try frame(JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
    }
    /// Writes all of `data` to the blocking descriptor `fd`, retrying on EINTR; false once a write fails.
    /// XP-103: DSBase's `Files.writeAll`, the same loop on macOS.
    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool { Files.writeAll(descriptor: fd, data) }
    public static func object(_ payload: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else { throw Failure.notObject }
        return object
    }

    /// Incremental: feed whatever arrived, get every complete payload. A frame over the cap is an error and the
    /// stream cannot be resynchronised, so the caller closes it.
    public struct Decoder {
        private var buffer = Data()
        public init() {}
        public mutating func append(_ bytes: Data) throws -> [Data] {
            buffer.append(bytes)
            var payloads: [Data] = []
            while buffer.count >= 4 {
                let start = buffer.startIndex
                let length = Int(buffer[start]) | Int(buffer[start + 1]) << 8 | Int(buffer[start + 2]) << 16 | Int(buffer[start + 3]) << 24
                guard length <= maxFrame else { throw Failure.tooLarge(length) }
                guard buffer.count >= 4 + length else { break }
                payloads.append(Data(buffer[(start + 4)..<(start + 4 + length)]))
                buffer = Data(buffer[(start + 4 + length)...])
            }
            return payloads
        }
    }

    /// `web-bridge.sock` in the data folder; `DS_CONTROL_WEB_SOCKET` overrides it (tests).
    public static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let path = environment["DS_CONTROL_WEB_SOCKET"], !path.isEmpty { return path }
        return AppFolders.data() + "/web-bridge.sock"
    }
}
