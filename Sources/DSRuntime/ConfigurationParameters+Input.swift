import DSConfig
import Foundation

// AC-CORE: the parameters as the touchpad and web layer take them; the parameters themselves are in the
// configuration library.
extension Configuration.Parameters {
    package var touch: TouchpadInput.Configuration {
        .init(sensitivity: numbers["touchpadSensitivity"]!, deadzone: numbers["touchpadDeadzone"]!, acceleration: numbers["touchpadAcceleration"]!,
              maximumGap: numbers["touchpadMaxGap"]!)
    }
    package var webTiming: WebLayer.Timing {
        .init(tapTime: numbers["webTapTime"]!, doubleWindow: comboDoubleWindow, chordWindow: numbers["webChordWindow"]!,
              repeatDelay: numbers["webRepeatDelay"]!, padInterval: numbers["webPadInterval"]!, stickInterval: numbers["webStickInterval"]!)
    }
}
