// What a connection asks of the app around it (`ConnectionRuntime`).

import DSConfig
import DSProtocol
import Foundation
import PAL

/// This computer's own feedback on the controller: light, trigger resistance, vibration.
package protocol ControllerFeedback {
    /// A connection is being made: nothing is written until `commit`.
    func prepare(scheduler: ConnectionScheduler)
    /// The light of the state that was in effect, for the first report.
    func restore(_ state: DesktopInput.State, at now: Double, light: Bool)
    /// Writes the first report. Anything but success ends the connection.
    func commit() -> HIDResult
    func resume(enabled: Bool)
    func suspend()
    /// Forgets what only held for the connection that ended.
    func clear()
    /// Writes the whole output state again.
    func flush()
    /// The app in front, for its resting trigger effect.
    func front(app: String?, in configuration: Configuration)
    /// Where the triggers are, in every frame.
    func travel(l2: Float, r2: Float)
}

package struct ConnectionHost {
    package var desk: DesktopControl
    package var feedback: any ControllerFeedback
    package var foreground: any ForegroundApp
    /// The Bluetooth microphone's and speaker's codec, made once for the connection's life.
    package var decoder: () -> any MicFrameDecoder
    package var encoder: () -> (any SpeakerFrameEncoder)?
    /// Takes how long one input report took, while that is measured (`--hid-stats`).
    package var inputTimer: () -> ((Double) -> Void)?
    package init(desk: DesktopControl, feedback: any ControllerFeedback, foreground: any ForegroundApp,
                 decoder: @escaping () -> any MicFrameDecoder, encoder: @escaping () -> (any SpeakerFrameEncoder)?,
                 inputTimer: @escaping () -> ((Double) -> Void)? = { nil }) {
        self.desk = desk; self.feedback = feedback; self.foreground = foreground
        self.decoder = decoder; self.encoder = encoder; self.inputTimer = inputTimer
    }
}
