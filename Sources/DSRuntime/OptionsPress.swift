import Foundation
import DSConfig

/// A deterministic recognizer. Time and press identities are supplied by its caller.
package struct OptionsPress {
    package enum Kind:Equatable {case short,long}
    package struct Intent:Equatable {package let id:UUID;package let kind:Kind}
    package struct Pending:Equatable {package let id:UUID;package let deadline:Double}
    private enum State {case ready,waiting(Pending),consumed,blocked}
    private let threshold:Double
    private var state=State.ready
    private var identity:UUID?
    private var lastTime:Double?
    package init(threshold:Double) {self.threshold=threshold}
    package var pending:Pending? {if case .waiting(let p)=state {return p};return nil}
    package func owns(_ id:UUID)->Bool {identity == id}
    package mutating func cancel(pressed:Bool) {
        identity=nil;state=pressed ? .blocked:.ready
    }
    package mutating func step(pressed:Bool,allowed:Bool=true,cancel:Bool=false,identity id:UUID,at now:Double)->Intent? {
        guard now.isFinite,lastTime.map({now >= $0}) ?? true else {
            self.cancel(pressed:pressed);return nil
        }
        lastTime=now
        guard allowed,!cancel else {self.cancel(pressed:pressed);return nil}
        switch state {
        case .blocked,.consumed:
            if !pressed {state = .ready}
        case .ready:
            if pressed {identity=id;state = .waiting(.init(id:id,deadline:now+threshold))}
        case .waiting(let p):
            // Compare the absolute deadline to avoid subtractive rounding at nonzero uptime.
            if now >= p.deadline {
                state=pressed ? .consumed:.ready
                return .init(id:p.id,kind:.long)
            }
            if !pressed {state = .ready;return .init(id:p.id,kind:.short)}
        }
        return nil
    }
}
