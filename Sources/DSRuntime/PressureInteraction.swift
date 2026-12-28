import Foundation
import DSBase
import DSConfig
import DSProtocol
import PAL

/// Identity is never reconstructed from a reusable device identifier or a counter alone.
package enum PressureInteraction {
    package struct Token: Equatable {
        package let connection: UUID
        package let generation: Int
        package let arm: UInt64
        package init(connection: UUID, generation: Int, arm: UInt64) {
            self.connection = connection; self.generation = generation; self.arm = arm
        }
    }
    package struct Demand: Equatable {
        package let token: Token
        package init(token: Token) { self.token = token }
    }
    package enum Phase { case ready, waiting, armed, observed, issued, isolated }
    package struct Confirmation {
        package init() {}
        package var phase: Phase = .ready
        package var token: Token?
        package var needsRelease = true
        private var touched=false
        private var peak: Float=0
        package var live: Bool { token != nil && phase != .isolated }
        package var isolated: Bool { phase == .isolated || phase == .issued }
        package mutating func released(_ sample: DesktopInput.Snapshot) {
            if sample.actualButtons.isDisjoint(with:[.l1,.right]),sample.actualR2.isFinite,sample.actualR2<0.2 {
                needsRelease=false
                if phase == .isolated { phase = .ready }
            }
        }
        package mutating func begin(_ token: Token) {
            self.token=token; phase = .waiting; needsRelease=true; touched=false; peak=0
        }
        package mutating func cancel() -> Token? {
            let old=token; token=nil; phase = .isolated; needsRelease=true; touched=false; peak=0
            return old
        }
        package mutating func receipt(_ token:Token, success:Bool) -> Bool {
            guard self.token==token,phase == .waiting else { return false }
            if success { phase = .armed; return true }
            return false
        }
        /// Returns preview/approval flags; cancellation remains distinguishable through token removal.
        package mutating func stroke(_ depth: Float) -> (preview:Bool, approve:Bool) {
            guard phase != .issued else { return (false,false) }
            guard depth.isFinite,(0...1).contains(depth) else { _=cancel(); return (false,false) }
            if phase == .waiting {
                if depth>=0.2 { _=cancel() }
                return (false,false)
            }
            guard phase == .armed || phase == .observed else { return (false,false) }
            if touched && depth<0.2 || phase == .observed && peak-depth>=0.05 {
                _=cancel(); return (false,false)
            }
            touched = touched || depth>=0.2
            if depth>=0.92 {
                guard phase == .observed else { _=cancel(); return (false,false) }
                phase = .issued; return (false,true)
            }
            if depth>=0.5 {
                let preview=phase != .observed
                phase = .observed; peak=max(peak,depth); return (preview,false)
            }
            return (false,false)
        }
    }

}
