// Pure desktop input rules. Time and physical button state come from the caller.
import Foundation
import DSBase
import DSConfig
import DSProtocol
import PAL
package enum DesktopInput {
    package typealias Button = PadButton   // AC-CORE: in the configuration library
    package enum Layer: Equatable { case disabled, base, macro }
    package typealias Mouse = DeskMouse
    package enum Side: Equatable { case left, right }
    package typealias Key = DeskKey
    package enum SwitchAction: Equatable { case begin, left, right, confirm, cancel }
    package struct State: Equatable {
        package var enabled = true
        package var sticksEnabled = true
        package var layer: Layer = .base
        package init(enabled: Bool = true, sticksEnabled: Bool = true, layer: Layer = .base) {
            self.enabled = enabled; self.sticksEnabled = sticksEnabled; self.layer = layer
        }
    }
    package struct Snapshot {
        package var buttons: Set<Button> = []
        package var l2: Float = 0
        package var r2: Float = 0
        package var leftX: Float = 0
        package var leftY: Float = 0
        package var rightX: Float = 0
        package var rightY: Float = 0
        package var l2IsVoice = false
        package var r2IsVoice = false
        package var physicalButtons: Set<Button>?
        package var physicalR2: Float?
        package var recoveryReady = true
        package var actualR3:Bool?
        package init(buttons: Set<Button> = [], l2: Float = 0, r2: Float = 0, leftX: Float = 0, leftY: Float = 0,
                     rightX: Float = 0, rightY: Float = 0, l2IsVoice: Bool = false, r2IsVoice: Bool = false,
                     physicalButtons: Set<Button>? = nil, physicalR2: Float? = nil, recoveryReady: Bool = true,
                     actualR3: Bool? = nil) {
            self.buttons = buttons; self.l2 = l2; self.r2 = r2; self.leftX = leftX; self.leftY = leftY
            self.rightX = rightX; self.rightY = rightY; self.l2IsVoice = l2IsVoice; self.r2IsVoice = r2IsVoice
            self.physicalButtons = physicalButtons; self.physicalR2 = physicalR2; self.recoveryReady = recoveryReady
            self.actualR3 = actualR3
        }
        package var actualButtons: Set<Button> { physicalButtons ?? buttons }
        package var actualR2: Float { physicalR2 ?? r2 }
    }
    package enum Cause: Equatable { case install, input, tick, r3(Bool), cancel, optionsDeadline(UUID) }
    package enum Output: Equatable {
        case configured(String,Configuration.Action,Bool?)
        case optionsAction(UUID,Configuration.Action)
        case mouse(Mouse, Bool), key(Key), move(Double, Double), scroll(Int32, Int32)
        case wall(Side, Bool), state(State), layer(Layer, Layer), resetMotion
        case shortcut(KeyTable.Shortcut), symbol(KeyTable.Symbol), switcher(SwitchAction)
        case notice(String)
        case interaction(PressureInteraction.Demand)
        case endInteraction(PressureInteraction.Token)
        case confirmReturn(PressureInteraction.Token)
        case confirmationArmed(PressureInteraction.Token)
    }

    /// All desktop semantics live here. Callers supply physical samples and monotonic time.
    package struct Engine {
        package private(set) var state: State
        package private(set) var r3Held = false
        package private(set) var cursorAllowed = false
        package private(set) var scrollAllowed = false
        package private(set) var touchpadAllowed = false
        private var active = false
        /// Last strong input; idle sleep reuses the R3+R2 lock path once it is too old.
        private var lastActivity = 0.0
        /// Only buttons or a stick / trigger past half travel count as use; touchpad and motion never do.
        package static func isStrong(_ s: Snapshot) -> Bool {
            !s.actualButtons.isEmpty || max(s.l2, s.r2) > 0.5 || hypot(s.leftX, s.leftY) > 0.5 || hypot(s.rightX, s.rightY) > 0.5
        }
        private var previous = Snapshot()
        private var blocked: Set<Button> = []
        private var mouseOwners: [Button:(Mouse,Output)] = [:]
        /// PROFILE-VIEW §18: the place each press output came from (`base.<slot>`, `macro.<slot>`), so the coordinator
        /// plays that place's feel; a repeat (a held arrow or △) is recorded with none and plays none. `takeOrigin`
        /// takes one; whatever is neither returned nor still waiting in a chord is dropped after each `handle`.
        private var origins:[(output:Output,place:String?)] = []
        private var repeating=false
        package static let maxOrigins=32
        package mutating func takeOrigin(_ output:Output)->String? {
            guard let index=origins.lastIndex(where:{$0.output == output}) else {return nil}
            return origins.remove(at:index).place
        }
        package let configuration:Configuration
        /// Interface keys (DS Control's own Profile) are the page's: here they are as good as unbound.
        private func action(_ slot:String,macro:Bool)->Configuration.Action? {
            (macro ? configuration.macro:configuration.base)[slot].flatMap {$0.interface ? nil:$0}
        }
        /// A key combination bound straight to an input fires once per press, never repeats (sticks: once per push).
        private static func once(_ output:Output)->Bool {if case .configured(_,.binding,_) = output {return true};return false}
        private var l1Since: Double?
        private var l3Since: Double?
        private var leftGesture = false
        private var leftArmed = false
        private var leftWall = false
        private var rightLatched = false
        private var baseL2Armed=false,baseR2Armed=false
        private var baseR3Since:Double?
        private var baseR3Consumed=false
        private var leftNeedsCenter = false
        private var rightNeedsCenter = false
        private var deleteRepeater = DeleteRepeater()
        private var optionsPress:OptionsPress
        package var optionsPending:OptionsPress.Pending? {optionsPress.pending}
        package func ownsOptions(_ id:UUID)->Bool {optionsPress.owns(id)}
        package mutating func cancelOptions(_ sample:Snapshot) {
            optionsPress.cancel(pressed:sample.actualButtons.contains(.options))
            if sample.actualButtons.contains(.options) {blocked.insert(.options)}
        }
        private func optionsAllowed(_ sample:Snapshot)->Bool {
            active && state.enabled && state.layer == .base && !switching &&
                !sample.actualButtons.contains(.l1) && !sample.actualButtons.contains(.r1) && !blocked.contains(.options) &&
                (!sample.actualButtons.contains(.options) || sample.buttons.contains(.options)) &&
                !voiceBlocked && !outputBlocked && !interacting && !(confirmation.isolated && confirmationHold) &&
                !((sample.actualR3 ?? r3Held) && sample.actualR2 >= rightThreshold) &&
                !(leftGesture && leftArmed && sample.buttons.contains(.l3) && !sample.l2IsVoice && sample.l2 >= rightThreshold)
        }
        private mutating func advanceOptions(_ sample:Snapshot,at now:Double)->[Output] {
            let allowed=optionsAllowed(sample)
            if !allowed,optionsPress.pending != nil {cancelOptions(sample)}
            let result=optionsPress.step(pressed:sample.actualButtons.contains(.options),allowed:allowed,identity:UUID(),at:now)
            let slot=result?.kind == .short ? "options":"optionsHold"
            guard let result,let action=action(slot,macro:false),action != .none else {return []}
            origins.append((.optionsAction(result.id,action),"base."+slot))
            return [.optionsAction(result.id,action)]
        }
        private var repeats: [Button: (since: Double, last: Double)] = [:]
        private let rightThreshold: Float
        private enum SwitchState { case idle, pending(Double), selecting, consumed }
        private var appState = SwitchState.idle
        package var voiceBlocked = false
        package var outputBlocked = false
        package var switching:Bool { if case .pending = appState { return true }; if case .selecting = appState { return true }; return false }
        /// The app switcher is up (a long R1), not merely pending.
        package var selecting:Bool { if case .selecting = appState { return true }; return false }
        package var l1Pending: Bool { l1Since != nil && state.layer != .macro }
        private var candidates: [Output] = []
        private var consumedL1 = false
        // Physical-hold facts survive ordinary layer/queue cleanup.
        private var physicalL1 = false
        /// L1+this arms the three-stage Return safeguard (D-pad ↓; ←/→ are Undo/Redo). CFG-INPUT: the key bound to
        /// `system_returnArm` in `input.gestures`; nil when nothing arms it.
        private let armButton:Button?
        /// CFG-INPUT: whether the built-in R3 + R2 / L3 + L2 recognisers are still bound (`input.gestures`).
        private let desktopGesture:Bool, sticksGesture:Bool
        private func armHeld(_ buttons:Set<Button>) -> Bool {armButton.map(buttons.contains) == true}
        private var rightSeen = false
        private var actionHistory = false
        private enum ArmIntent { case idle, release, spent }
        private var armIntent = ArmIntent.idle
        private var overflow = false
        private var r2Armed = false
        private var resetSince: Double?
        private var pendingZoom: Output?
        private var lastZoom: Double?
        private var customStickLatched=false
        private var modalRepeats: [Button:(since:Double,last:Double)] = [:]
        private var connection=UUID()
        private var interactionGeneration=0
        private var armSerial:UInt64=0
        private var confirmation=PressureInteraction.Confirmation()
        private var confirmationHold=false
        private var insuranceTail=false
        private var interactionTime=0.0
        private var lastInputTime=0.0
        package mutating func prepareGeneration(_ generation:Int) {interactionGeneration=generation}
        package var interacting:Bool { confirmation.live || armIntent == .release }
        /// The Return guard is armed, or was under this same L1 hold (L1 does nothing else until it is let go).
        package var guarding:Bool { interacting || confirmationHold }
        package func owns(_ token:PressureInteraction.Token) -> Bool { confirmation.token==token }
        package func ownsArmed(_ token:PressureInteraction.Token) -> Bool { owns(token) && confirmation.phase == .armed }
        private mutating func newToken() -> PressureInteraction.Token {
            if armSerial == UInt64.max { connection=UUID();armSerial=0 }
            armSerial += 1
            return .init(connection:connection,generation:interactionGeneration,arm:armSerial)
        }
        package mutating func wallReceipt(_ token:PressureInteraction.Token,success:Bool) -> [Output] {
            guard confirmation.token==token,confirmation.phase == .waiting else { return [] }
            if confirmation.receipt(token,success:success) { return [.notice(L10n.t("app.desktopInput.confirmArmed.status")),.confirmationArmed(token)] }
            return cancelInteractions()
        }
        package mutating func cancelInteractions() -> [Output] {
            var out:[Output]=[]
            if interacting || confirmation.token != nil {
                armIntent = .spent
                if let token=confirmation.cancel() { out += [.endInteraction(token),.notice(L10n.t("app.desktopInput.confirmEnded.status"))] }
            }
            return out
        }
        private mutating func beginConfirmation(at now:Double) -> Output {
            let token=newToken()
            armIntent = .spent; confirmation.begin(token); confirmationHold=true;consumedL1=true;interactionTime=now
            return .interaction(.init(token:token))
        }
        private static func isAt(_ output:Output) -> Bool {
            if case .symbol(.at)=output {return true}
            if case .configured(_,let action,_)=output {return action == .at}
            return false
        }
        private mutating func resetPhysicalChord(_ sample:Snapshot) {
            physicalL1=sample.actualButtons.contains(.l1)
            rightSeen=physicalL1 && armHeld(sample.actualButtons)
            actionHistory=false;armIntent = .idle
        }
        private mutating func freeze(_ sample:Snapshot,at now:Double) -> [Output] {
            let start=l1Since
            let out=stopButtons(sample,at:now)+stopMotion(sample)
            l1Since=start
            return out
        }

        /// L1 let go under the guard: its hold ends here too. Left standing, L1 counted as pending and refused voice
        /// input until its next press (issue 31).
        private mutating func leaveGuardLayer(_ sample:Snapshot) -> [Output] {
            guard !sample.actualButtons.contains(.l1) else {return []}
            l1Since=nil; clearChord()
            guard state.layer != .base else {return []}
            let left=state.layer
            state.layer = .base
            return [.layer(left,.base)]
        }

        private mutating func clearChord() {
            candidates=[]; consumedL1=false; overflow=false; resetSince=nil; pendingZoom=nil; lastZoom=nil; customStickLatched=false; r2Armed=false
        }
        package mutating func shield(_ sample:Snapshot, at now:Double) -> [Output] {
            modalRepeats.removeAll()
            return stopButtons(sample,at:now)+stopMotion(sample)
        }
        package mutating func cancelSwitch(_ sample:Snapshot,at now:Double) -> [Output] {
            guard switching else { return [] }
            appState = sample.buttons.contains(.r1) ? .consumed:.idle
            modalRepeats.removeAll()
            return [.switcher(.cancel)] + shield(sample,at:now)
        }
        private mutating func finishInteraction(_ sample:Snapshot,at now:Double) -> [Output] {
            appState = .idle;modalRepeats.removeAll()
            return shield(sample,at:now)
        }
        private mutating func selection(_ sample:Snapshot,pressed:Set<Button>,cause:Cause,at now:Double) -> [Output] {
            // Cancellation wins even when this same sample first observes R1-up.
            if case .selecting = appState,pressed.contains(.circle) { return cancelSwitch(sample,at:now) }
            var out:[Output]=[]
            if case .pending(let start)=appState {
                blocked.formUnion(sample.buttons.subtracting([.r1]))
                if now-start > configuration.parameters.r1HoldTime {
                    appState = .selecting;out.append(.switcher(.begin))
                } else if !sample.buttons.contains(.r1) {
                    out += finishInteraction(sample,at:now);out += baseAction(.r1);return out
                } else { cursorAllowed=false;scrollAllowed=false;return out }
            }
            if !sample.buttons.contains(.r1) {
                out += finishInteraction(sample,at:now);out.append(.switcher(.confirm));return out
            }
            if sample.buttons.contains(.left),sample.buttons.contains(.right) {
                blocked.formUnion([.left,.right]);modalRepeats.removeAll()
            } else {
                for button:Button in [.left,.right] {
                    if !sample.buttons.contains(button) { modalRepeats[button]=nil;continue }
                    guard !blocked.contains(button) else {continue}
                    let action=Output.switcher(button == .left ? .left:.right)
                    if pressed.contains(button) { modalRepeats[button]=(now,now);out.append(action) }
                    else if cause == .tick,let r=modalRepeats[button],now-r.since >= 0.4-1e-12,now-r.last >= 0.05-1e-12 {
                        modalRepeats[button]=(r.since,now);out.append(action)
                    }
                }
            }
            blocked.formUnion(sample.buttons.subtracting([.r1,.circle,.left,.right,.l3]))
            cursorAllowed=false;scrollAllowed=false
            return out
        }
        package static func slot(_ button:Button)->String {PadButton.slot(button)}
        private mutating func mapped(_ slot:String,macro:Bool,down:Bool?=nil)->Output? {
            guard let output=slotOutput(slot,macro:macro,down:down) else {return nil}
            if down != false {
                origins.append((output,repeating ? nil:(macro ? "macro.":"base.")+slot))
            }
            return output
        }
        private func slotOutput(_ slot:String,macro:Bool,down:Bool?)->Output? {
            guard let action=action(slot,macro:macro),action != .none else {return nil}
            if action == .handoff {return .configured(slot,action,down)}
            if configuration.macros[action.rawValue]?.mode == .hold {return .configured(slot,action,down)}
            let defaults=macro ? Configuration.builtIn.macro:Configuration.builtIn.base
            if action != defaults[slot] {return .configured(slot,action,down)}
            if let mouse=action.mouse {return .mouse(mouse,down ?? true)}
            if let key=action.key {return .key(key)}
            if let shortcut=action.shortcut {return .shortcut(shortcut)}
            if let symbol=action.symbol {return .symbol(symbol)}
            return nil
        }
        private mutating func macro(_ button:Button)->Output? {mapped(Self.slot(button),macro:true)}
        /// The voice input one of these buttons is bound to, on the L1 layer or on its own.
        private mutating func dictation(_ buttons:Set<Button>)->Output? {
            for button in Button.allCases where buttons.contains(button) && button != armButton {
                for macro in [true,false] where action(Self.slot(button),macro:macro).map(configuration.dictates) == true {
                    return mapped(Self.slot(button),macro:macro,down:true)
                }
            }
            return nil
        }
        private mutating func baseSlotAction(_ slot:String)->[Output] {
            guard let action=action(slot,macro:false),action != .none else {return []}
            if let mouse=action.mouse {
                guard !mouseOwners.values.contains(where:{$0.0==mouse}) else {return []}
                return [mapped(slot,macro:false,down:true)!,mapped(slot,macro:false,down:false)!]
            }
            return mapped(slot,macro:false).map {[$0]} ?? []
        }
        private mutating func baseAction(_ button:Button)->[Output] {baseSlotAction(Self.slot(button))}
        private func release(_ output:Output)->Output {
            switch output {
            case .mouse(let m,_):return .mouse(m,false)
            case .configured(let source,let a,_):return .configured(source,a,false)
            default:preconditionFailure("mouse owner requires mouse output")
            }
        }
        private mutating func releaseOwner(_ button:Button)->[Output] {
            guard let owner=mouseOwners.removeValue(forKey:button) else {return []}
            return mouseOwners.values.contains(where:{$0.0==owner.0}) ? []:[release(owner.1)]
        }
        private mutating func enqueue(_ output:Output?) {
            consumedL1=true
            guard let output,!(rightSeen && Self.isAt(output)) else { return }
            actionHistory=true
            guard !overflow else { return }
            guard candidates.count < 16 else { candidates=[]; pendingZoom=nil; overflow=true; return }
            candidates.append(output)
        }
        private func permitted(_ output:Output)->Bool {
            if rightSeen,Self.isAt(output) {return false}
            guard r3Held else {return true}
            if case .symbol = output {return false}
            if case .configured(_,let action,_) = output {return action.symbol == nil}
            return true
        }
        private mutating func commit(_ sample:Snapshot, at now:Double) -> [Output] {
            var out:[Output]=[]
            if overflow { out.append(.notice(L10n.t("app.desktopInput.overflow.status"))) }
            else {
                for action in candidates {
                    if permitted(action) {out.append(action)}
                }
                if let zoom=pendingZoom,permitted(zoom) {
                    if Self.once(zoom) {if !customStickLatched {out.append(zoom);customStickLatched=true}}
                    else {out.append(zoom);lastZoom=now}
                }
            }
            candidates=[]; pendingZoom=nil
            return out
        }

        package init(enabled: Bool = true, sticksEnabled: Bool = true, rightThreshold: Float = 0.92, configuration:Configuration = .builtIn) {
            self.configuration=configuration
            optionsPress=OptionsPress(threshold:configuration.parameters.optionsHoldThreshold)
            deleteRepeater=DeleteRepeater(delay:configuration.parameters.repeatDelay,interval:configuration.parameters.repeatInterval)
            state = State(enabled: enabled, sticksEnabled: sticksEnabled, layer: enabled ? .base : .disabled)
            self.rightThreshold = rightThreshold
            armButton=configuration.input.armKey.flatMap {key in Button.allCases.first {Self.slot($0) == key}}
            desktopGesture=configuration.input.desktopBuiltIn;sticksGesture=configuration.input.sticksBuiltIn
        }

        private mutating func stopButtons(_ sample: Snapshot, at now: Double) -> [Output] {
            cancelOptions(sample)
            var releases:[Output]=[]
            for button in Button.allCases {releases += releaseOwner(button)}
            blocked = sample.buttons
            l1Since = nil
            l3Since = nil
            repeats.removeAll()
            _ = deleteRepeater.handle(.activate(pressed: sample.buttons.contains(.triangle)), at: now)
            return releases
        }

        private mutating func stopMotion(_ sample: Snapshot) -> [Output] {
            touchpadAllowed = false
            leftNeedsCenter = hypot(sample.leftX, sample.leftY) > configuration.parameters.cursorDeadzone
            rightNeedsCenter = hypot(sample.rightX, sample.rightY) > configuration.parameters.scrollDeadzone
            cursorAllowed = false
            scrollAllowed = false
            return [.resetMotion]
        }

        private func layer(for sample: Snapshot, at now: Double) -> Layer {
            guard state.enabled else { return .disabled }
            if sample.buttons.contains(.l1), let start = l1Since, now - start > configuration.parameters.l1HoldTime { return .macro }
            return .base
        }

        /// Desktop control on ⇄ off: everything in flight ends, the walls come down (the safety floor: the moment the
        /// switch flips, no wall stays). The built-in R3 + R2, idle sleep and any other `system_desktop` gesture share it.
        private mutating func switchDesktop(_ sample:Snapshot,from oldState:State,at now:Double) -> [Output] {
            var out:[Output]=[]
            state.enabled.toggle()
            lastActivity = now
            out += cancelInteractions()
            out += cancelSwitch(sample,at:now)
            clearChord()
            out += stopButtons(sample, at: now) + stopMotion(sample)
            leftGesture = false; leftArmed = false
            if leftWall { out.append(.wall(.left, false)); leftWall = false }
            state.layer = layer(for: sample, at: now)
            if oldState.layer != state.layer { out.append(.layer(oldState.layer, state.layer)) }
            out.append(.state(state))
            return out
        }
        private mutating func switchSticks(_ sample:Snapshot) -> [Output] {
            cancelOptions(sample)
            state.sticksEnabled.toggle()
            pendingZoom=nil; lastZoom=nil
            return stopMotion(sample)
        }
        /// CFG-INPUT: another gesture bound to `system_desktop` / `system_sticks` (`GestureStage`). Works while desktop
        /// control is off, so it can always be switched back on.
        package mutating func toggleDesktop(_ sample:Snapshot,at now:Double) -> [Output] {
            guard active else {return []}
            let oldState=state
            var out=switchDesktop(sample,from:oldState,at:now)
            if r3Held,desktopGesture {rightLatched=true}
            out.append(.wall(.right,false))
            return out
        }
        package mutating func toggleSticks(_ sample:Snapshot) -> [Output] {
            guard active else {return []}
            var out=switchSticks(sample)
            leftArmed=false
            if leftWall {out.append(.wall(.left,false));leftWall=false}
            out.append(.state(state))
            return out
        }

        package mutating func handle(_ sample: Snapshot, cause: Cause = .input, at now: Double) -> [Output] {
            let out=step(sample,cause:cause,at:now)
            let kept=out+candidates+(pendingZoom.map {[$0]} ?? [])
            origins.removeAll {entry in !kept.contains(entry.output)}
            if origins.count > Self.maxOrigins {origins.removeFirst(origins.count-Self.maxOrigins)}
            return out
        }
        private mutating func step(_ sample: Snapshot, cause: Cause, at now: Double) -> [Output] {
            // A deadline observes cancellation conditions, but must not consume other edges,
            // advance layer/repeat timers, or execute either insurance recognizer.
            if case .optionsDeadline(let id)=cause {
                guard optionsPress.pending?.id == id else {return []}
                return advanceOptions(sample,at:now)
            }
            touchpadAllowed = false
            var out: [Output] = []
            let oldState = state
            if cause == .cancel {
                out += cancelInteractions()
                out += cancelSwitch(sample,at:now)
                clearChord()
                out += stopButtons(sample, at: now) + stopMotion(sample)
                _ = deleteRepeater.handle(.suspend, at: now)
                active = false
                leftGesture = false; leftArmed = false; leftWall = false
                r3Held = false; rightLatched = false
                baseL2Armed=false;baseR2Armed=false;baseR3Since=nil;baseR3Consumed=false
                state.layer = .disabled
                resetPhysicalChord(sample)
                return out + [.wall(.left, false), .wall(.right, false), .state(state)]
            }
            if cause == .install {
                optionsPress=OptionsPress(threshold:configuration.parameters.optionsHoldThreshold)
                connection=UUID(); confirmation = .init(); confirmationHold=false; insuranceTail=false
                confirmation.released(sample); interactionTime=now;lastInputTime=now;lastActivity=now
                appState = .idle; clearChord()
                active = true
                leftGesture = false; leftArmed = false; leftWall = false
                r3Held = false; rightLatched = false
                baseL2Armed=sample.l2<0.2;baseR2Armed=sample.r2<0.2;baseR3Since=nil;baseR3Consumed=false
                out += stopButtons(sample, at: now) + stopMotion(sample)
                previous = sample
                resetPhysicalChord(sample)
                state.layer = layer(for: sample, at: now)
                return out + [.wall(.left, false), .wall(.right, false), .state(state)]
            }
            guard active else { return [] }
            if sample.l2<0.2 {baseL2Armed=true}
            if sample.r2<0.2 {baseR2Armed=true}
            let press=configuration.parameters.pressThreshold
            let baseL2Crossed=sample.l2>=press && baseL2Armed
            let baseR2Crossed=sample.r2>=press && baseR2Armed
            let r3WasHeld=r3Held
            let l3WasHeld=previous.buttons.contains(.l3)
            if baseL2Crossed {baseL2Armed=false}
            if baseR2Crossed {baseR2Armed=false}
            if r3Held,sample.r2>=0.5 {baseR3Consumed=true}
            let held=sample.actualButtons.contains(.l1)
            if held,!physicalL1 {resetPhysicalChord(sample)}
            physicalL1=held
            if held,armHeld(sample.actualButtons) {
                rightSeen=true
                candidates.removeAll(where:Self.isAt)
                if let pendingZoom,Self.isAt(pendingZoom) {self.pendingZoom=nil}
            }
            // Keep the old hold's @ filter through the release sample's commit.
            defer {
                if !held {
                    resetPhysicalChord(sample)
                    // Cancellation may have set needsRelease during this sample.
                    // Honor its actual complete release without requiring a second idle frame.
                    confirmation.released(sample)
                }
            }
            if optionsPress.pending != nil,!optionsAllowed(sample) {cancelOptions(sample)}
            let validInteractionTime=now.isFinite && now>=lastInputTime
            if validInteractionTime {lastInputTime=now}
            blocked.formIntersection(sample.buttons)
            let pressed = sample.buttons.subtracting(previous.buttons).subtracting(blocked)
            let released = previous.buttons.subtracting(sample.buttons)
            if released.contains(.square) { repeats[.square] = nil }
            defer { previous = sample }
            confirmation.released(sample)
            if !sample.actualButtons.contains(.l1) { confirmationHold=false }

            // Right safety deliberately retains the original callback/reset and tick rules.
            var baseR3Release=false
            if case .r3(let down) = cause {
                if r3Held, sample.r2>=rightThreshold { resetSince=nil }
                // A release callback may be the first observation of R2 travel.
                // Consume it while the old R3 hold still owns this gesture.
                if r3Held, sample.r2 > 0.5 { r2Armed=false }
                if down {
                    baseR3Since = sample.buttons.contains(.l1) || sample.r2>=0.2 ? nil:now
                    baseR3Consumed=false
                } else {
                    baseR3Release=baseR3Since.map {now-$0>=0 && now-$0<=configuration.parameters.stickClickTime} == true && !baseR3Consumed && sample.r2<0.2 && !sample.buttons.contains(.l1)
                    baseR3Since=nil;baseR3Consumed=false
                }
                r3Held = down
                rightLatched = false
                if desktopGesture {out.append(.wall(.right, down))}
                if down, l1Since != nil, sample.buttons.contains(.l1), !switching {
                    consumedL1=true; resetSince=now
                }
            }
            if sample.l2 >= 0.2 { l3Since = nil }
            if Self.isStrong(sample) { lastActivity = now }
            let idleLimit = configuration.parameters.idleSleepMinutes * 60
            let idle = state.enabled && idleLimit > 0 && now - lastActivity >= idleLimit
            if cause == .tick, idle || r3Held && desktopGesture {
                if idle || sample.r2 >= rightThreshold && !rightLatched {
                    if !idle { rightLatched = true }
                    return out + switchDesktop(sample,from:oldState,at:now)
                } else if sample.r2 < 0.2 { rightLatched = false }
            }
            guard state.enabled else { return out }
            // A pending right toggle owns the next tick; don't let simultaneous left/action inputs win earlier.
            if r3Held, sample.r2 >= rightThreshold { resetSince=nil }
            if cause != .tick, r3Held, desktopGesture, !rightLatched, sample.r2 >= rightThreshold { return out }

            if pressed.contains(.l3) {
                leftGesture = true
                l3Since = sample.l2 < 0.2 && !sample.buttons.contains(.l1) ? now : nil
            }
            let shortL3 = released.contains(.l3) && l3Since.map { now - $0 <= configuration.parameters.stickClickTime } == true

            if sample.buttons.contains(.l3), leftGesture, sticksGesture, !sample.l2IsVoice {
                if interacting || confirmationHold { insuranceTail=true; l3Since=nil }
                if !leftWall { out.append(.wall(.left, true)); leftWall = true }
                if sample.l2 < 0.2 { leftArmed = true }
                if sample.l2 >= rightThreshold, leftArmed {
                    leftArmed = false
                    l3Since = nil
                    out += switchSticks(sample)
                }
            } else {
                leftGesture = false; leftArmed = false
                if leftWall { out.append(.wall(.left, false)); leftWall = false }
            }
            if sample.buttons.contains(.l1) {baseR3Consumed=true}

            if insuranceTail,sample.l2<0.2,!sample.buttons.contains(.l3) { insuranceTail=false }
            if interacting {
                let invalid = !validInteractionTime || now<interactionTime || !sample.actualR2.isFinite || !(0...1).contains(sample.actualR2)
                interactionTime=now
                let confirmationCancel = !sample.actualButtons.contains(.l1) ||
                    !pressed.subtracting([.l1,.l3]).subtracting(armButton.map {[$0]} ?? []).isEmpty
                var request:Output?,speech:Output?
                let waitingInvalid=armIntent == .release && (sample.actualR2>=0.5 || !sample.recoveryReady || sample.r2IsVoice ||
                    actionHistory || state.sticksEnabled && !rightNeedsCenter && abs(sample.rightY)>configuration.parameters.zoomDeadzone &&
                    abs(sample.rightY)>=abs(sample.rightX) && slotOutput(sample.rightY>0 ? "rightStickUp":"rightStickDown",macro:true,down:nil) != nil)
                if invalid || r3Held || voiceBlocked || outputBlocked || !state.enabled || confirmationCancel || waitingInvalid {
                    out += cancelInteractions()
                    if !sample.actualButtons.contains(.r1),case .consumed = appState {appState = .idle}
                    // Pressing voice input ends the guard and starts it at once; any other press only ends the guard.
                    if !invalid,!r3Held,!voiceBlocked,!outputBlocked,state.enabled,sample.actualButtons.contains(.l1) {
                        speech=dictation(pressed.subtracting([.l1,.l3]))
                    }
                } else if armIntent == .release,sample.actualR2<0.2 {
                    request=beginConfirmation(at:now)
                } else if confirmation.live,let token=confirmation.token {
                    let result=confirmation.stroke(sample.actualR2)
                    if result.preview { out.append(.notice(L10n.t("app.desktopInput.preview.status"))) }
                    if result.approve { out.append(.confirmReturn(token)) }
                    if confirmation.token == nil { out += [.endInteraction(token),.notice(L10n.t("app.desktopInput.confirmCancelled.status"))] }
                }
                out += freeze(sample,at:now)+leaveGuardLayer(sample)
                if let request {out.append(request)}
                if let speech {out.append(speech)}
                if state != oldState {out.append(.state(state))}
                return out
            }
            if confirmation.isolated && confirmationHold {
                // Voice input still starts under the rest of this L1 hold.
                let speech=r3Held || voiceBlocked || outputBlocked ? nil:dictation(pressed.subtracting([.l1,.l3]))
                out += freeze(sample,at:now)+leaveGuardLayer(sample)
                if let speech {out.append(speech)}
                if state != oldState {out.append(.state(state))}
                return out
            }

            // A failed OS release blocks business output, never either insurance.
            // Run the safety recognizers above and consume the sampled edges here.
            if outputBlocked {
                out += cancelSwitch(sample,at:now)+shield(sample,at:now)
                if state != oldState {out.append(.state(state))}
                return out
            }
            if case .consumed = appState {
                // The consumed physical hold is also a recovery barrier. Preserve
                // insurance recognition above, but never leak fresh desktop keys.
                if !sample.buttons.contains(.r1) { appState = .idle }
                out += shield(sample,at:now)
                if state != oldState {out.append(.state(state))}
                return out
            }
            if switching, pressed.contains(.l1) {
                out += cancelSwitch(sample,at:now)
            }
            if switching {
                out += selection(sample,pressed:pressed,cause:cause,at:now)
                if state != oldState {out.append(.state(state))}
                return out
            }
            if case .idle = appState, !voiceBlocked, !sample.buttons.contains(.l1),
               layer(for:sample,at:now) == .base, pressed.contains(.r1),!blocked.contains(.r1) {
                appState = .pending(now)
                out += shield(sample,at:now)
                if state != oldState {out.append(.state(state))}
                return out
            }

            if pressed.contains(.l1) {
                clearChord(); l1Since=now; r2Armed=sample.r2 < 0.2
                if !insuranceTail,sample.buttons.contains(.l3), !pressed.contains(.l3), !blocked.contains(.l3) { enqueue(macro(.l3)) }
                if sample.buttons.contains(.l3) { l3Since=nil }
                rightNeedsCenter=hypot(sample.rightX,sample.rightY)>configuration.parameters.scrollDeadzone
                if case .r3(true)=cause { consumedL1=true; resetSince=now }
            }
            let inChord = l1Since != nil && sample.buttons.contains(.l1)
            if inChord {
                for button in Button.allCases where pressed.contains(button) && button != .l1 && button != .home && !blocked.contains(button) {
                    if button == armButton {consumedL1=true;continue}
                    if button == .l3,insuranceTail {continue}
                    if button == .l3 { l3Since=nil }
                    if button == .r1,r3Held {consumedL1=true}
                    else {enqueue(macro(button))}
                }
                if sample.r2 < 0.2 { r2Armed=true }
                if sample.r2 > 0.5, r2Armed {
                    r2Armed=false
                    if r3Held {consumedL1=true}
                    if !r3Held, !sample.r2IsVoice { enqueue(mapped("r2",macro:true)) }
                }
                if hypot(sample.rightX,sample.rightY)<=configuration.parameters.scrollDeadzone { rightNeedsCenter=false;customStickLatched=false }
                if state.sticksEnabled, !rightNeedsCenter, abs(sample.rightY)>configuration.parameters.zoomDeadzone, abs(sample.rightY)>=abs(sample.rightX) {
                    let zoom=mapped(sample.rightY>0 ? "rightStickUp":"rightStickDown",macro:true)
                    if let zoom,permitted(zoom),!(customStickLatched && Self.once(zoom)) {
                        actionHistory=true
                        if state.layer != .macro { pendingZoom=zoom; consumedL1=true }
                    }
                }
            }
            if inChord,armHeld(pressed),armIntent == .idle {
                armIntent = .spent
                if validInteractionTime,held,!actionHistory,!confirmation.needsRelease,sample.recoveryReady,
                   !sample.r2IsVoice,sample.actualR2.isFinite,(0..<0.5).contains(sample.actualR2),!r3Held,!voiceBlocked {
                    var request:Output?
                    if sample.actualR2<0.2 {request=beginConfirmation(at:now)}
                    else {armIntent = .release;confirmationHold=true;consumedL1=true;interactionTime=now}
                    out += freeze(sample,at:now)
                    if let request {out.append(request)}
                    return out
                }
            }
            if case .r3(false)=cause, let start=resetSince {
                resetSince=nil
                if now-start<=configuration.parameters.stickClickTime {
                    if inChord, state.layer != .macro { enqueue(mapped("r3",macro:true)) }
                    else { out += commit(sample,at:now);if let action=mapped("r3",macro:true),permitted(action) {actionHistory=true;out.append(action)} }
                }
            }
            let l1Hold=configuration.parameters.l1HoldTime
            let shortL1 = released.contains(.l1) && !consumedL1 && l1Since.map { now - $0 <= l1Hold } == true
            let missedHold = released.contains(.l1) && l1Since.map { now - $0 > l1Hold } == true && state.layer != .macro
            if inChord && (state.layer == .macro || l1Since.map { now-$0>l1Hold } == true) || released.contains(.l1) && l1Since != nil {
                out += commit(sample,at:now)
                // No held chord action may fall through to a base press or repeat.
                blocked.formUnion(sample.buttons.subtracting([.l1,.l3]))
            }
            let target = layer(for: sample, at: now)
            let changedLayer = target != state.layer || missedHold
            if changedLayer {
                let start = l1Since
                let rightWasCentered = !rightNeedsCenter
                let newL3 = pressed.contains(.l3) && sample.l2 < 0.2
                out += stopButtons(sample, at: now) + stopMotion(sample)
                if sample.buttons.contains(.l1), target == .macro || pressed.contains(.l1) {
                    l1Since = start
                    blocked.remove(.l1)
                    if target == .macro { rightNeedsCenter = !rightWasCentered }
                }
                if newL3, target == .base { l3Since = now; blocked.remove(.l3) }
                if missedHold {
                    out += [.layer(state.layer, .macro), .layer(.macro, target)]
                } else { out.append(.layer(state.layer, target)) }
                state.layer = target
            }
            if !changedLayer, state.layer == .base {
                if shortL1 { out += baseAction(.l1) }
                if shortL3 { out += baseAction(.l3) }
                if baseR3Release {out += baseSlotAction("r3")}
            }
            if released.contains(.l1) { l1Since = nil }
            if released.contains(.l3) { l3Since = nil }

            // Physical releases bypass the new-action layer gate.
            for button:Button in [.cross,.circle] {
                if !sample.buttons.contains(button) {out += releaseOwner(button)}
            }
            if state.layer == .base, !inChord {
                let fresh = pressed.subtracting(blocked)
                if fresh.contains(.home) {out += baseSlotAction("home")}
                if baseL2Crossed,!sample.l2IsVoice,!l3WasHeld,!sample.buttons.contains(.l3) {out += baseSlotAction("l2")}
                if baseR2Crossed,!sample.r2IsVoice,!r3WasHeld,!r3Held,!sample.buttons.contains(.l3) {out += baseSlotAction("r2")}
                for button:Button in [.cross,.circle] where fresh.contains(button) {
                    let slot=Self.slot(button)
                    if let mouse=action(slot,macro:false)?.mouse,let output=mapped(slot,macro:false,down:true) {
                        let occupied=mouseOwners.values.contains {$0.0==mouse}
                        mouseOwners[button]=(mouse,output)
                        if !occupied {out.append(output)}
                    } else {out += baseAction(button)}
                }
                // Pace held Backspace independently of faster arrow repeats. A tap always acts immediately.
                if fresh.contains(.square) {
                    out += baseAction(.square)
                    if action("square", macro: false) == .backspace { repeats[.square] = (now, now) }
                } else if cause == .tick, sample.buttons.contains(.square), !blocked.contains(.square),
                          let held = repeats[.square], now - held.since >= configuration.parameters.repeatDelay,
                          now - held.last >= max(0.09, configuration.parameters.repeatInterval),
                          action("square", macro: false) == .backspace {
                    repeats[.square] = (held.since, now)
                    repeating = true; out += baseAction(.square); repeating = false
                }
                if fresh.contains(.create) { out += baseAction(.create) }
                let deletion: DeleteRepeater.Input = cause == .tick
                    ? .tick(pressed: sample.buttons.contains(.triangle)) : .button(pressed: sample.buttons.contains(.triangle))
                let repeatTriangle=deleteRepeater.handle(deletion, at: now)
                let triangleAction=action("triangle",macro:false) ?? .none
                let oneShotTriangle=triangleAction == .escape || Self.once(.configured("",triangleAction,nil)) || triangleAction.mouse != nil
                if !blocked.contains(.triangle),
                   (oneShotTriangle ? fresh.contains(.triangle) : repeatTriangle) {
                    repeating = !fresh.contains(.triangle);out += baseAction(.triangle);repeating=false
                }
                for (button, key): (Button, Key) in [(.up, .up), (.down, .down), (.left, .left), (.right, .right)] {
                    if !sample.buttons.contains(button) { repeats[button] = nil; continue }
                    guard cause == .tick, !blocked.contains(button) else { continue }
                    if let action=action(Self.slot(button),macro:false),Self.once(.configured("",action,nil)) || action.mouse != nil {
                        if repeats[button] == nil {repeats[button]=(now,now);out += baseAction(button)}
                    } else if let repeatState = repeats[button] {
                        if now - repeatState.since > configuration.parameters.repeatDelay, now - repeatState.last > configuration.parameters.repeatInterval {
                            repeats[button] = (repeatState.since, now); repeating=true;out += baseAction(button);repeating=false
                        }
                    } else { _=key;repeats[button] = (now, now); out += baseAction(button) }
                }
            }
            if hypot(sample.leftX, sample.leftY) <= configuration.parameters.cursorDeadzone { leftNeedsCenter = false }
            if hypot(sample.rightX, sample.rightY) <= configuration.parameters.scrollDeadzone { rightNeedsCenter = false;customStickLatched=false }
            cursorAllowed = state.sticksEnabled && !leftNeedsCenter
            touchpadAllowed = state.sticksEnabled && state.layer != .macro && !inChord
            scrollAllowed = state.sticksEnabled && !rightNeedsCenter && state.layer != .macro && !inChord
            if state.layer == .macro, inChord, state.sticksEnabled, !rightNeedsCenter,
               abs(sample.rightY)>configuration.parameters.zoomDeadzone, abs(sample.rightY)>=abs(sample.rightX),
               lastZoom.map({now-$0>=configuration.parameters.zoomInterval}) ?? true {
                if let action=mapped(sample.rightY>0 ? "rightStickUp":"rightStickDown",macro:true),permitted(action) {
                    actionHistory=true
                    if Self.once(action) {if !customStickLatched {out.append(action);customStickLatched=true}}
                    else {out.append(action);lastZoom=now}
                }
                consumedL1=true
            }
            if state != oldState { out.append(.state(state)) }
            out += advanceOptions(sample,at:now)
            return out
        }
    }

    package static func speedMultiplier(l2: Float, r2: Float, r3Held: Bool) -> Double {
        Configuration.builtIn.parameters.multiplier(l2:l2,r2:r2,r3:r3Held)
    }

    package struct DeleteRepeater {
        package var delay:Double=0.4,interval:Double=0.05
        package enum Input {
            case activate(pressed: Bool)
            case suspend
            case button(pressed: Bool)
            case tick(pressed: Bool)
        }

        private enum State {
            case suspended, blocked, ready
            case waiting(until: Double)
            case repeating(next: Double)
        }
        private var state: State = .suspended
        package init(delay:Double=0.4,interval:Double=0.05) { self.delay=delay; self.interval=interval }

        /// Returns at most one intent. Only ticks may emit a repeated delete.
        package mutating func handle(_ input: Input, at now: Double) -> Bool {
            let pressed: Bool
            let canRepeat: Bool
            switch input {
            case .activate(let held):
                state = held ? .blocked : .ready
                return false
            case .suspend:
                state = .suspended
                return false
            case .button(let held):
                pressed = held
                canRepeat = false
            case .tick(let held):
                pressed = held
                canRepeat = true
            }
            if case .suspended = state { return false }
            if !pressed {
                state = .ready
                return false
            }
            switch state {
            case .suspended, .blocked:
                return false
            case .ready:
                state = .waiting(until: now + delay)
                return true
            case .waiting(let deadline):
                guard canRepeat, now >= deadline else { return false }
                state = .repeating(next: now + interval)
                return true
            case .repeating(let deadline):
                guard canRepeat, now >= deadline else { return false }
                // Schedule from this emission, never catch up missed intervals.
                state = .repeating(next: now + interval)
                return true
            }
        }
    }
}
