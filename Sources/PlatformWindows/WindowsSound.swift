// Recording from the system's default microphone and playing on its default output (XP-209), which the user chooses in the
// system's settings, or on one output the user picked in the app (`WindowsAudioOutputs`).
import CWinShim
import DSBase
import Foundation

public struct WindowsSoundError: Error, CustomStringConvertible {
    public let code: UInt32
    /// The user keeps programs from the microphone (Settings, Privacy).
    public var denied: Bool { code == 0x8007_0005 }
    public var description: String { "0x" + String(code, radix: 16) }
}

/// 16-bit mono at `rate`, in blocks of about 10 ms on the audio thread, until `stop` or until the device goes.
public final class WindowsMicrophone: @unchecked Sendable {
    private let rate: Int, loopback: Bool, device: String?, take: (UnsafeBufferPointer<Int16>) -> Void
    private var open: OpaquePointer?                      // the caller's thread

    /// `loopback`: what the computer plays instead of the microphone (tests). `device`: an endpoint id instead of the default input.
    public init(rate: Int, loopback: Bool = false, device: String? = nil, take: @escaping (UnsafeBufferPointer<Int16>) -> Void) {
        self.rate = rate; self.loopback = loopback; self.device = device; self.take = take
    }
    deinit { stop() }
    public var running: Bool { open.map { ds5_audio_recording($0) != 0 } ?? false }
    public func start() throws {
        stop()
        var error: UInt32 = 0
        let taken: ds5_audio_take = { context, samples, frames in
            Unmanaged<WindowsMicrophone>.fromOpaque(context!).takeUnretainedValue().take(UnsafeBufferPointer(start: samples, count: Int(frames)))
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        open = device.map { ds5_audio_record(UInt32(rate), 0, wide($0), taken, me, &error) } ?? ds5_audio_record(UInt32(rate), loopback ? 1 : 0, nil, taken, me, &error)
        if open == nil { throw WindowsSoundError(code: error) }
    }
    /// Nothing is taken after this returns.
    public func stop() {
        if let open { ds5_audio_record_close(open) }
        open = nil
    }
}

/// Plays one sound: pause, seek and speed. The speed changes the pitch with it.
public final class WindowsPlayer: @unchecked Sendable {
    private struct State { var samples: [Float], step: Double, rate: Double, at = 0.0, playing = false }
    private let state: Lock<State>, sampleRate: Double, device: String?
    private var open: OpaquePointer?

    /// `device`: an endpoint id instead of the system's own output.
    public init(samples: [Float], rate: Double, device: String? = nil) {
        sampleRate = rate; self.device = device
        state = Lock(initialState: State(samples: samples, step: rate / 48_000, rate: 1))
    }
    deinit { stop() }

    public var duration: Double { state.withLock { Double($0.samples.count) } / sampleRate }
    public var position: Double { state.withLock { $0.at } / sampleRate }
    public var playing: Bool { state.withLock { $0.playing } }
    /// From where it was; from the start once it has ended.
    public func play() throws {
        if playing { return }
        stop()
        state.withLock { if $0.at >= Double($0.samples.count) { $0.at = 0 }; $0.playing = true }
        var error: UInt32 = 0
        let fill: ds5_audio_fill = { context, frames, channels in
            Unmanaged<WindowsPlayer>.fromOpaque(context!).takeUnretainedValue().fill(Int(frames), channels![0]!) ? 1 : 0
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let device { open = ds5_audio_open_device(wide(device), fill, me, &error) } else { open = ds5_audio_open(nil, fill, me, &error) }
        if open == nil { state.withLock { $0.playing = false }; throw WindowsSoundError(code: error) }
    }
    /// Stays where it is.
    public func stop() {
        if let open { ds5_audio_close(open) }
        open = nil
        state.withLock { $0.playing = false }
    }
    public func seek(_ seconds: Double) { state.withLock { $0.at = max(0, min(seconds * sampleRate, Double($0.samples.count))) } }
    public func setRate(_ rate: Double) { state.withLock { $0.rate = rate } }

    private func fill(_ frames: Int, _ out: UnsafeMutablePointer<Float>) -> Bool {
        state.withLock { state in
            for i in 0..<frames {
                let index = Int(state.at)
                guard index < state.samples.count else { state.playing = false; return false }
                let next = index + 1 < state.samples.count ? state.samples[index + 1] : 0, part = Float(state.at - Double(index))
                out[i] = state.samples[index] * (1 - part) + next * part
                state.at += state.step * state.rate
            }
            return true
        }
    }
}
