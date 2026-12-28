import Foundation
import DSConfig

/// Pure recognition. The caller supplies monotonic time; no timer owns an output.
package struct TouchpadPress {
    package enum Intent:Equatable {case space(UUID),start(UUID),stop(UUID),double(UUID)}
    package struct Pending {package let id:UUID;package let deadline:Double}
    private enum State {case ready,waiting(Pending),tapped(Pending),starting(UUID),long(UUID),consumed,blocked}
    private let threshold:Double
    private var state=State.ready
    private var identity:UUID?
    private var pressed=false
    private var lastTime:Double?
    /// R12: set when a double-tap is bound; only then does a short press wait this long before counting as a tap.
    package var doubleWindow:Double?
    package init(threshold:Double) {self.threshold=threshold}
    package var pending:Pending? {
        switch state {case .waiting(let p),.tapped(let p):return p;default:return nil}
    }
    package func owns(_ id:UUID)->Bool {identity==id}
    package func isStarting(_ id:UUID)->Bool {if case .starting(let current)=state {return current==id};return false}
    package var committed:Bool {if case .long=state {return true};return false}
    package mutating func cancel(pressed:Bool) {
        self.pressed=pressed;identity=nil;state=pressed ? .blocked:.ready
    }
    package mutating func deadline(_ id:UUID,pressed:Bool,allowed:Bool,at now:Double)->[Intent] {
        guard pending?.id==id else {return []}
        return step(pressed:pressed,allowed:allowed,identity:id,at:now)
    }
    package mutating func step(pressed:Bool,allowed:Bool=true,identity id:UUID,at now:Double)->[Intent] {
        self.pressed=pressed
        // A committed voice owns its stop even when new starts are no longer allowed.
        if case .long(let id)=state {
            if !pressed {state = .ready;return [.stop(id)]}
            return []
        }
        guard now.isFinite,lastTime.map({now >= $0}) ?? true else {cancel(pressed:pressed);return []}
        lastTime=now
        guard allowed else {cancel(pressed:pressed);return []}
        switch state {
        case .ready:
            if pressed {identity=id;state = .waiting(.init(id:id,deadline:now+threshold))}
        case .waiting(let p):
            if now >= p.deadline {state = .starting(p.id);return [.start(p.id)]}
            if !pressed {
                if let window=doubleWindow {state = .tapped(.init(id:p.id,deadline:now+window));return []}
                state = .ready;return [.space(p.id)]
            }
        case .tapped(let p):
            if pressed {state = .consumed;return [.double(p.id)]}
            if now >= p.deadline {state = .ready;return [.space(p.id)]}
        case .starting:break // Reentrant release is remembered until the start receipt.
        case .consumed,.blocked:
            if !pressed {state = .ready}
        case .long:break
        }
        return []
    }
    package mutating func acknowledgeStart(_ id:UUID,success:Bool)->[Intent] {
        guard owns(id),isStarting(id) else {return []}
        state=pressed ? (success ? .long(id):.consumed):.ready
        return success && !pressed ? [.stop(id)]:[]
    }
}
