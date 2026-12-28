import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Suppress only inputs held at installation. Each channel rearms independently.
package struct ConnectionInputGate {
    private var blocked: Set<DesktopInput.Button>
    private var leftLow: Bool, rightLow: Bool, r3Blocked: Bool
    private var leftCentered=true,rightCentered=true
    private var cursorDeadzone:Float=0.1,scrollDeadzone:Float=0.12
    package init(initial: DesktopInput.Snapshot, r3: Bool,requireCenter:Bool=false,configuration:Configuration = .builtIn) {
        blocked=initial.buttons; leftLow=initial.l2>=0.2; rightLow=initial.r2>=0.2; r3Blocked=r3
        cursorDeadzone=configuration.parameters.cursorDeadzone;scrollDeadzone=configuration.parameters.scrollDeadzone
        leftCentered = !requireCenter || hypot(initial.leftX,initial.leftY)<=cursorDeadzone
        rightCentered = !requireCenter || hypot(initial.rightX,initial.rightY)<=scrollDeadzone
    }
    package mutating func filter(_ sample: DesktopInput.Snapshot, cause: DesktopInput.Cause) -> (DesktopInput.Snapshot,DesktopInput.Cause) {
        var output=sample, next=cause
        blocked.formIntersection(sample.buttons); output.buttons.subtract(blocked)
        if leftLow { if sample.l2<0.2 { leftLow=false }; output.l2=0 }
        if rightLow { if sample.r2<0.2 { rightLow=false }; output.r2=0 }
        if r3Blocked {
            if case .r3(false)=cause { r3Blocked=false }
            if case .r3=cause { next = .input }
        }
        output.physicalButtons=sample.actualButtons; output.physicalR2=sample.actualR2
        if !leftCentered {
            if hypot(sample.leftX,sample.leftY)<=cursorDeadzone {leftCentered=true}
            output.leftX=0;output.leftY=0
        }
        if !rightCentered {
            if hypot(sample.rightX,sample.rightY)<=scrollDeadzone {rightCentered=true}
            output.rightX=0;output.rightY=0
        }
        output.recoveryReady=blocked.isEmpty && !rightLow && !r3Blocked
        return (output,next)
    }
}
