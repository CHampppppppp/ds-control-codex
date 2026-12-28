// The Bluetooth controller's microphone in DS Control's own recordings on Windows (XP-302, the in-app half).
//
// On a Mac the microphone reaches every program through the audio plug-in; Windows has no such device yet (D4). So
// the shared capture (BluetoothCapture: open the microphone while DS Control records, decode its Opus reports) writes
// its 48 kHz PCM here, and the notes' and the workshop's recorders take it from here instead of the system's
// microphone while the controller is connected over Bluetooth, or is on the other computer (Hop): its sound comes over the
// network in bursts, which a recording takes as they come and a microphone the system plays in real time cannot. Over USB
// the controller is a system microphone and the recorders use the system's default input as before.
import DSAudio
import DSBase
import DSRuntime
import Foundation
import PlatformWindows

/// The system's default input.
private final class SystemMicrophone: MicrophoneFeed {
    private let microphone: WindowsMicrophone
    init(rate: Int, take: @escaping (UnsafeBufferPointer<Int16>) -> Void) { microphone = WindowsMicrophone(rate: rate, take: take) }
    var running: Bool { microphone.running }
    func start() throws {
        print("record_from_system")
        do { try microphone.start() } catch let error as WindowsSoundError {
            throw error.code == 0x8007_0490 ? MicrophoneProblem.unavailable : .refused(error.description)      // no such device
        }
    }
    func stop() { microphone.stop() }
}

package final class ControllerMicrophone: @unchecked Sendable {
    package static let shared = ControllerMicrophone()
    private struct State { var written: UInt64 = 0, takers: [Int: (UnsafeBufferPointer<Float>) -> Void] = [:], next = 0 }
    private let state = Lock(initialState: State())
    /// The capture brings the controller's sound: it is on Bluetooth, or on the other computer (the desk sets it).
    package var inUse: () -> Bool = { false }

    /// The capture's side: what it writes comes here; "pulled" is simply "something was written since".
    package var region: BluetoothAudioRegion {
        .init(begin: { [state] in state.withLock { $0.written } }, pulled: { [state] in state.withLock { $0.written } },
              write: { [state] pcm, frames in
                  let takers = state.withLock { s -> [(UnsafeBufferPointer<Float>) -> Void] in s.written += 1; return Array(s.takers.values) }
                  let block = UnsafeBufferPointer(start: pcm, count: Int(frames))
                  for take in takers { take(block) }
              })
    }

    /// A recorder's source: the controller while the capture brings its sound, the system's microphone otherwise.
    package func feed(rate: Int, take: @escaping (UnsafeBufferPointer<Int16>) -> Void) -> any MicrophoneFeed {
        inUse() ? Feed(self, rate: rate, take: take) : SystemMicrophone(rate: rate, take: take)
    }
    /// The same for the workshop, which keeps its samples as fractions.
    package func fractions(rate: Int, take: @escaping (UnsafeBufferPointer<Float>) -> Void) -> any MicrophoneFeed {
        feed(rate: rate) { block in block.map { Float($0) / 32768 }.withUnsafeBufferPointer(take) }
    }

    /// XP-302, D4: everything the capture writes, for as long as the program runs (the USB microphone).
    package func listen(_ take: @escaping (UnsafeBufferPointer<Float>) -> Void) { _ = add(take) }

    fileprivate func add(_ take: @escaping (UnsafeBufferPointer<Float>) -> Void) -> Int {
        state.withLock { s in s.next += 1; s.takers[s.next] = take; return s.next }
    }
    fileprivate func remove(_ key: Int) { state.withLock { _ = $0.takers.removeValue(forKey: key) } }

    /// 48 kHz float to 16-bit at `rate` (48 kHz divided by a whole number: the notes' 24 kHz, the workshop's 48 kHz),
    /// averaging each group of samples.
    final class Feed: MicrophoneFeed, @unchecked Sendable {
        private let hub: ControllerMicrophone, step: Int, take: (UnsafeBufferPointer<Int16>) -> Void
        private var key: Int?
        private var carry = Lock(initialState: (sum: Float(0), count: 0))
        init(_ hub: ControllerMicrophone, rate: Int, take: @escaping (UnsafeBufferPointer<Int16>) -> Void) {
            self.hub = hub; self.step = max(1, 48_000 / max(1, rate)); self.take = take
        }
        var running: Bool { key != nil && hub.inUse() }
        /// `BluetoothCapture` opens the controller's microphone up to five times, a second apart, before it gives up.
        var firstSoundLimit: TimeInterval { 6 }
        func start() throws {
            stop()
            print("record_from_controller")
            key = hub.add { [weak self] block in self?.convert(block) }
        }
        func stop() { if let key { hub.remove(key) }; key = nil }

        func convert(_ block: UnsafeBufferPointer<Float>) {
            var out = [Int16]()
            out.reserveCapacity(block.count / step + 1)
            carry.withLock { carry in
                for sample in block {
                    carry.sum += sample; carry.count += 1
                    if carry.count == step {
                        out.append(Int16(max(-1, min(1, carry.sum / Float(step))) * 32767))
                        carry = (0, 0)
                    }
                }
            }
            out.withUnsafeBufferPointer(take)
        }
    }
}
