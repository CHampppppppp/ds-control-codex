// The controller's USB output on Windows: channels 1/2 its speaker or headphones, 3/4 the left and right voice coil
// (XP-209). The system's volume and mute do not reach the coils, so
// they are left as the user has them.
//
// An open stream keeps the computer awake, so it ends after a while of silence and opens again for the next sound,
// about 30 ms late. Off the engine's thread: opening waits for the system.
import CWinShim
import DSBase
import Foundation
import WinSDK

public final class WindowsPadAudio: @unchecked Sendable {
    /// Fills `frames` samples of each channel; on the audio thread, so it waits for nothing.
    public typealias Render = (_ frames: Int, _ coilLeft: UnsafeMutablePointer<Float>, _ coilRight: UnsafeMutablePointer<Float>,
                               _ audioLeft: UnsafeMutablePointer<Float>, _ audioRight: UnsafeMutablePointer<Float>) -> Void
    public enum Failure: Error, CustomStringConvertible {
        case noDevice, system(UInt32)
        public var description: String {
            switch self {
            case .noDevice: "no USB controller output"
            case .system(let code): "0x" + String(code, radix: 16)
            }
        }
    }
    private let render: Render, quietFrames: Int
    private var quiet = 0                                // audio thread only, while it runs
    private let stream = Lock(initialState: OpaquePointer?.none)

    public init(quietSeconds: Double = 60, render: @escaping Render) {
        self.render = render
        quietFrames = Int(quietSeconds * 48_000)
    }
    deinit { stop() }

    public var running: Bool { stream.withLock { $0.map { ds5_audio_running($0) != 0 } ?? false } }

    /// Opens it on the controller that is there; nothing to do while it runs. From one thread at a time.
    public func start() throws {
        if running { return }
        stop()
        var infos = [ds5_hid_info](repeating: ds5_hid_info(), count: 16)
        let count = ds5_hid_enumerate(0x054C, &infos, Int32(infos.count))
        var problem = Failure.noDevice
        for index in 0..<Int(count) where infos[index].product == 0x0CE6 || infos[index].product == 0x0DF2 {
            let path = withUnsafeBytes(of: &infos[index].path) { Array($0.bindMemory(to: UInt16.self)) }
            var error: UInt32 = 0
            quiet = 0
            if let opened = ds5_audio_open(path, { context, frames, channels in
                Unmanaged<WindowsPadAudio>.fromOpaque(context!).takeUnretainedValue().fill(Int(frames), channels!) ? 1 : 0
            }, Unmanaged.passUnretained(self).toOpaque(), &error) {
                stream.withLock { $0 = opened }
                return
            }
            if error != 0x8007_0490 { problem = .system(error) }
        }
        throw problem
    }
    public func stop() {
        let open = stream.withLock { stream -> OpaquePointer? in defer { stream = nil }; return stream }
        if let open { ds5_audio_close(open) }
    }

    private func fill(_ frames: Int, _ channels: UnsafePointer<UnsafeMutablePointer<Float>?>) -> Bool {
        guard let left = channels[0], let right = channels[1], let coilLeft = channels[2], let coilRight = channels[3] else { return false }
        render(frames, coilLeft, coilRight, left, right)
        var sounds = false
        for channel in [left, right, coilLeft, coilRight] where !sounds { for i in 0..<frames where channel[i] != 0 { sounds = true; break } }
        quiet = sounds ? 0 : quiet + frames
        return quiet < quietFrames
    }
}
