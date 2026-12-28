import Foundation

/// CFG-CORE · 键位和手势 (INPUT): actions, key plans, the button layers (`base`, `macro`), macros, combo `triggers`,
/// `returnGuard` and the menu texts, with their checks. Parsed in `Configuration.overlay` in the order they always were.
extension Configuration {
    package enum Action: RawRepresentable, CaseIterable, Equatable {
        case none, mouse_left, mouse_right, mouse_middle
        case `return`, shift_return, backspace, cmd_grave, cmd_tab, tab, shift_tab, escape, space
        case arrow_up, arrow_down, arrow_left, arrow_right
        case paste, copy, cut, undo, selectAll, redo, save, interrupt, zoomIn, zoomOut, reset, slash, at, dictation, dictation_toggle
        /// Hands the controller to the other Mac and back. See `Handoff`.
        case handoff
        /// Design VOICE R2: starts a recording, or ends the one running. See `MemoSession`.
        case memo_record
        /// X2 (GH#4): opens the floating keyboard, or closes it. See `PadKeyboard`.
        case keyboard_toggle
        /// AIDA: opens the small Agent chat over the app in front, or puts it away. See `AidaFlow`.
        case aida_toggle
        /// HOP-WHEEL: in the skill wheel only: a folder whose droplets are the linked computers. See `HopWheel`.
        case computers
        case media_play, media_next, media_prev, volume_up, volume_down, volume_mute, screenshot_full, screenshot_area
        /// TSK-PAD-NATIVE: interface keys, only in DS Control's own Profile (`Configuration.selfApp`). They go to the
        /// page as `pad` / `padScroll` (spec §7.1), never to the system; `pad_move` / `pad_scroll` sit on the sticks.
        case pad_up, pad_down, pad_left, pad_right, pad_confirm, pad_back, pad_primary, pad_options
        case pad_prevTab, pad_nextTab, pad_prevSection, pad_nextSection, pad_home, pad_move, pad_scroll
        /// A user macro, a key combination bound directly to one input, and literal text.
        case user(String), binding(Int), text(String)
        /// Opens an app (bundle ID), a link or a file, like a macro's `open` step (the skill wheel's 打开 App).
        case open(String)
        /// CFG-INPUT (design 4.1): the system functions, bound only in `input.gestures`. Desktop control on / off, the
        /// stick lock, arming the Return guard, bringing the app up, the web layer, and opening a skill wheel by name.
        case system_desktop, system_sticks, system_returnArm, system_showApp, system_webHints
        case system_wheel(String)
        package static let allCases:[Action] = [
            .none,.mouse_left,.mouse_right,.mouse_middle,.return,.shift_return,.backspace,.cmd_grave,.cmd_tab,.tab,.shift_tab,.escape,.space,
            .arrow_up,.arrow_down,.arrow_left,.arrow_right,.paste,.copy,.cut,.undo,.selectAll,.redo,.save,.interrupt,.zoomIn,.zoomOut,.reset,.slash,.at,.dictation,.dictation_toggle,.handoff,.memo_record,.keyboard_toggle,.aida_toggle,.computers,
            .media_play,.media_next,.media_prev,.volume_up,.volume_down,.volume_mute,.screenshot_full,.screenshot_area,
            .pad_up,.pad_down,.pad_left,.pad_right,.pad_confirm,.pad_back,.pad_primary,.pad_options,
            .pad_prevTab,.pad_nextTab,.pad_prevSection,.pad_nextSection,.pad_home,.pad_move,.pad_scroll,
            .system_desktop,.system_sticks,.system_returnArm,.system_showApp,.system_webHints
        ]
        /// A system action (`input.gestures` only).
        package var system:Bool {rawValue.hasPrefix("system_")}
        /// A wheel's name: what `SkillWheel.open` takes and `wheels.<name>` is keyed by.
        package static func validWheelName(_ name:String) -> Bool {
            (1...32).contains(name.utf8.count) && name.allSatisfy {$0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0))}
        }
        /// The page's key for an interface key on a button.
        package var padKey:PadKey? {rawValue.hasPrefix("pad_") ? PadKey(rawValue:String(rawValue.dropFirst(4))) : nil}
        /// Any interface key, the stick ones included: the engine leaves these alone.
        package var interface:Bool {rawValue.hasPrefix("pad_")}
        /// `text:` and `open:` carry their value as unpadded base64url.
        private static func decoded(_ encoded:Substring)->String? {
            let base64=encoded.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
            let padded=base64+String(repeating:"=",count:(4-base64.count%4)%4)
            return Data(base64Encoded:padded).flatMap {String(data:$0,encoding:.utf8)}
        }
        private static func encoded(_ value:String)->String {
            Data(value.utf8).base64EncodedString().replacingOccurrences(of:"+",with:"-")
                .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        }
        package init?(rawValue:String) {
            if rawValue.hasPrefix("text:") {
                guard let value=Self.decoded(rawValue.dropFirst(5)),KeyTable.validText(value),Action.text(value).rawValue==rawValue else {return nil}
                self = .text(value)
            } else if rawValue.hasPrefix("open:") {
                guard let value=Self.decoded(rawValue.dropFirst(5)),KeyTable.validOpen(value),Action.open(value).rawValue==rawValue else {return nil}
                self = .open(value)
            } else if rawValue.hasPrefix("binding:") {
                let number=String(rawValue.dropFirst("binding:".count))
                guard let value=Int(number),(1...256).contains(value),String(value)==number else {return nil}
                self = .binding(value)
            } else if rawValue.hasPrefix("system_wheel:") {
                let name=String(rawValue.dropFirst("system_wheel:".count))
                guard Self.validWheelName(name) else {return nil}
                self = .system_wheel(name)
            } else if rawValue.hasPrefix("user:") {
                let name=String(rawValue.dropFirst(5))
                guard !name.isEmpty,name.count<=40,name==name.trimmingCharacters(in:.whitespacesAndNewlines),
                      !name.contains("."),!name.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else {return nil}
                self = .user(name)
            } else {
                guard let known=Self.byName[rawValue] else {return nil}
                self=known
            }
        }
        package var rawValue:String {
            if case .user(let name)=self {return "user:"+name}
            if case .binding(let number)=self {return "binding:"+String(number)}
            if case .text(let value)=self {return "text:"+Self.encoded(value)}
            if case .open(let value)=self {return "open:"+Self.encoded(value)}
            if case .system_wheel(let name)=self {return "system_wheel:"+name}
            return String(describing:self)
        }
        // `String(describing:)` reflects at run time; parsing used to name every case for each lookup.
        private static let byName:[String:Action]=Dictionary(uniqueKeysWithValues:allCases.map {(String(describing:$0),$0)})
        package var mouse: DeskMouse? {
            switch self { case .mouse_left:return .left;case .mouse_right:return .right;case .mouse_middle:return .center;default:return nil }
        }
        package var key: DeskKey? {
            switch self {
            case .shift_return:return .lineBreak;case .return:return .enter;case .backspace:return .backspace;case .cmd_grave:return .window
            case .cmd_tab:return .app;case .tab:return .tab;case .shift_tab:return .backTab;case .escape:return .escape;case .space:return .space
            case .arrow_up:return .up;case .arrow_down:return .down;case .arrow_left:return .left;case .arrow_right:return .right
            default:return nil
            }
        }
        package var shortcut: KeyTable.Shortcut? { KeyTable.Shortcut(rawValue:rawValue) }
        package var symbol: KeyTable.Symbol? { self == .slash ? .slash : self == .at ? .at:nil }
        package var media: MediaKey? { MediaKey(rawValue:rawValue) }
        /// Voice input, held or tapped.
        package var dictates: Bool { self == .dictation || self == .dictation_toggle }
        package var opens: Bool { if case .open=self {return true}; return false }
        package var logName:String {
            if case .text=self {return "text"}
            if case .open=self {return "open"}
            if shortcut != nil {
                return "macro_" + (self == .selectAll ? "select_all" : self == .zoomIn ? "zoom_in" : self == .zoomOut ? "zoom_out":rawValue)
            }
            return symbol != nil ? "symbol_" + rawValue:rawValue
        }
    }
    /// XP-104: the keys of a macro, neutral (`Key`). The App turns them into its system's codes where it posts them.
    package struct KeyPlan: Equatable {
        package enum Mode:String {case tap,hold}
        /// The keys in the order they go down (modifiers first, as written).
        package let chord:[Key]
        package let mode:Mode
        /// Schema 2: this plan's keys for the other systems (`{"mac": […], "win": […]}`), kept as read and written back.
        package var otherSystems:[KeyCatalog.System:[Key]]=[:]
        /// The system `chord` was written for. Key codes and a plain list of names are a Mac's (every file before
        /// Windows; plans made in code are too); names per system say whose they are. Pressed elsewhere it goes through `SystemChords`.
        package var source:KeyCatalog.System = .mac
        package var key:Key {chord.last!}
        package var modifiers:KeyModifiers {chord.dropLast().reduce(into:KeyModifiers()) {held,key in
            if let modifier=KeyTable.modifier(for:key) {held.formUnion(modifier)}
        }}
        /// The schema-1 numbers (macOS virtual key codes); nil when a key has none (the Windows key, say).
        package var macCodes:[Int]? {
            let codes=chord.compactMap(\.macCode)
            return codes.count == chord.count ? codes:nil
        }
        package init(chord:[Key],mode:Mode = .tap,source:KeyCatalog.System = .mac) {self.chord=chord;self.mode=mode;self.source=source}
        /// The left key of each held role, in the order the configuration always wrote them, then the key.
        package init(key:Key,modifiers:KeyModifiers,mode:Mode = .tap,source:KeyCatalog.System = .mac) {
            let order:[(KeyModifiers,KeyCatalog.Role)]=[(.primary,.primary),(.shift,.shift),(.alt,.alt),(.control,.control),(.system,.system)]
            self.chord=order.compactMap {modifiers.contains($0.0) ? Key.left($0.1):nil}+[key]
            self.mode=mode;self.source=source
        }
        /// A tap with its own keys on each system, as reading the two lists here gives it (`keyPlan`): this system's first.
        package init(mac:[Key],win:[Key]) {
            let here=KeyCatalog.System.current
            self.init(chord:here == .win ? win:mac,mode:.tap,source:here)
            otherSystems=here == .win ? [.mac:mac]:[.win:win]
        }
        /// Whether two of its keys are one key on Windows (Primary and Control are both Ctrl there): XP-104's warning.
        package var collidesOnWindows:Bool {
            let roles=Set(chord.compactMap(\.role))
            return roles.contains(.primary) && roles.contains(.control)
        }
    }
    package static let defaultMacros:[String:KeyPlan] = {
        // The shipped plans are a Mac's; on Windows they go through `SystemChords` (⌘⇧3 is Win+PrintScreen there).
        var plans=Dictionary(uniqueKeysWithValues:KeyTable.Shortcut.allCases.map {($0.rawValue,KeyPlan(key:$0.chord.0,modifiers:$0.chord.1,source:.mac))})
        plans["cmd_grave"]=KeyPlan(key:.backquote,modifiers:.primary,source:.mac)
        plans["dictation"]=KeyPlan(chord:[.fn],mode:.hold,source:.mac)   // Fn, held while talking
        // Fn, tapped to start and to end; on Windows, Doubao's own toggle key, right Alt+Space
        // (maintainer 2026-12-22; with the left Alt it is Windows' window menu, and Doubao does not take it).
        plans["dictation_toggle"]=KeyPlan(mac:[.fn],win:[Key(name:"AltRight")!,.space])
        return plans
    }()
    /// base → macro → macros → triggers, as `overlay` always read them.
    package static func overlayLayers(_ root:[String:JSON],into result:inout Self) throws {
            for (name,defaults) in [("base",shippedGlobal.base),("macro",shippedGlobal.macro)] {
                if let value=root[name] {
                    let fields=try object(value,name,keys:Set(defaults.keys))
                    for (slot,value) in fields {
                        guard case .string(let id)=value,let action=Action(rawValue:id) else {throw Invalid(name+"."+slot,L10n.t("app.config.bindings.slot.action.error"))}
                        guard action != .dictation || Self.holdsDictation(name,slot) else {throw Invalid(name+"."+slot,L10n.t("app.config.bindings.slot.dictationHold.error"))}
                        if name == "base" {result.base[slot]=action} else {result.macro[slot]=action}
                    }
                }
            }
            if let value=root["macros"] {
                guard case .object(let supplied)=value else {throw Invalid("macros",L10n.t("app.config.bindings.macros.shape.error"))}
                guard supplied.keys.filter({$0.hasPrefix("user:")}).count<=32 else {throw Invalid("macros",L10n.t("app.config.bindings.macros.userLimit.error"))}
                guard supplied.keys.filter({$0.hasPrefix("binding:")}).count<=256 else {throw Invalid("macros",L10n.t("app.config.bindings.macros.bindingLimit.error"))}
                for (id,value) in try object(value,"macros",keys:Set(result.macros.keys).union(supplied.keys.filter {
                    switch Action(rawValue:$0) {case .user?,.binding?:return true;default:return false}
                })) {
                    if id.hasPrefix("user:"),value.fields?["steps"] != nil {
                        result.sequences[id]=try macroSteps(value,"macros."+id);result.macros[id]=nil
                        continue
                    }
                    result.sequences[id]=nil
                    result.macros[id]=try keyPlan(value,"macros."+id,over:result.macros[id])
                }
                // Design 13: the toggle got its own key; older files sent the hold key for both.
                if supplied["dictation"] != nil,supplied["dictation_toggle"] == nil,let hold=result.macros["dictation"] {
                    // Those files are a Mac's: Windows keeps its own toggle key.
                    let toggle=defaultMacros["dictation_toggle"]!
                    result.macros["dictation_toggle"]=KeyPlan(mac:hold.keys(on:.mac) ?? toggle.keys(on:.mac)!,win:toggle.keys(on:.win)!)
                }
            }
            if let value=root["triggers"] {
                guard case .object(let fields)=value,fields.count<=64 else {throw Invalid("triggers",L10n.t("app.config.bindings.triggers.shape.error"))}
                var written=Set<Bindings.Trigger>()
                for (text,value) in fields.sorted(by:{$0.key<$1.key}) {
                    guard let trigger=Bindings.Trigger(text) else {throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.gesture.error"))}
                    guard written.insert(trigger).inserted else {throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.duplicate.error"))}
                    // R3 may be one of a group held together (both sticks: the keyboard's factory shortcut), never alone.
                    guard Set(trigger.inputs).isDisjoint(with:trigger.group ? ["l2","r2"]:["l2","r2","r3"]),Set(trigger.prefix).isDisjoint(with:["r2","r3"]) else {
                        throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.fixedKeys.error"))
                    }
                    guard trigger.prefix != ["l1"] else {throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.l1Prefix.error"))}
                    // CFG-INPUT: a trigger pulled to the end only in a hold of a group; the touchpad is not watched there yet.
                    guard trigger.group || Set(trigger.inputs).isDisjoint(with:Bindings.fulls) else {throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.fullPull.error"))}
                    guard !trigger.group || trigger.inputs.allSatisfy({Bindings.touch[$0] == nil}) else {throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.groupTouchpad.error"))}
                    guard case .string(let id)=value,let action=Action(rawValue:id),action != .dictation else {
                        throw Invalid("triggers."+text,L10n.t("app.config.bindings.triggers.action.error"))
                    }
                    result.triggers[trigger]=action
                }
            }
    }
    /// returnGuard, then the checks every action shares (macros defined, held keys only where a release is seen).
    package static func overlayGuard(_ root:[String:JSON],into result:inout Self) throws {
            if let value=root["returnGuard"] {
                guard let id=value.text,let action=Action(rawValue:id) else {throw Invalid("returnGuard",L10n.t("app.config.bindings.returnGuard.action.error"))}
                result.returnGuard=action
            }
            var actions:[(String,Action)]=[]
            actions.append(contentsOf:result.base.map {("base."+$0.key,$0.value)})
            actions.append(contentsOf:result.macro.map {("macro."+$0.key,$0.value)})
            actions.append(contentsOf:result.triggers.map {("triggers."+$0.key.key,$0.value)})
            actions.append(("returnGuard",result.returnGuard))
            actions.append(contentsOf:Self.wheelActions(result.wheel,"wheel"))
            let trashed:[(String,Action)]=result.trash.flatMap {entry in [("trash."+entry.key,entry.value.action)]+entry.value.apps.map {("trash."+entry.key,$0.value)}}
            for (path,action) in trashed {
                if case .binding=action,result.macros[action.rawValue] == nil {throw Invalid(path,L10n.t("app.config.bindings.macro.undefined.error"))}
                if case .user=action,result.macros[action.rawValue] == nil,result.sequences[action.rawValue] == nil {throw Invalid(path,L10n.t("app.config.bindings.macro.undefined.error"))}
            }
            for (path,action) in actions {
                // CFG-INPUT (design 4.1): system actions are bound in `input.gestures`, Global only.
                if action.system {
                    throw Invalid(path,action == .system_desktop || action == .system_sticks ? L10n.t("app.config.bindings.system.globalOnly.error")
                                  : L10n.t("app.config.bindings.system.gesturesOnly.error"))
                }
                // HOP-WHEEL: a folder of computers has a place in the wheel, and nothing to do on a key.
                if action == .computers,!path.hasPrefix("wheel") {throw Invalid(path,L10n.t("app.config.bindings.computers.wheelOnly.error"))}
                switch action {
                case .user,.binding:
                    guard result.macros[action.rawValue] != nil || result.sequences[action.rawValue] != nil else {throw Invalid(path,L10n.t("app.config.bindings.macro.undefined.error"))}
                default:break
                }
                // A held plan needs a release: only inputs whose release the engine sees can keep it down.
                let slot=String(path.split(separator:".").last ?? "")
                let unsupported=path.hasPrefix("base.") ? baseHoldUnsupported:path.hasPrefix("macro.") ? macroHoldUnsupported:nil
                if result.macros[action.rawValue]?.mode == .hold,action != .dictation,unsupported?.contains(slot) ?? true {
                    throw Invalid(path,L10n.t("app.config.bindings.hold.release.error"))
                }
            }
            let guarded=result.returnGuard
            guard guarded == .return || result.keyPlan(guarded) != nil || result.sequences[guarded.rawValue] != nil else {
                throw Invalid("returnGuard",L10n.t("app.config.bindings.returnGuard.output.error"))
            }
    }
    /// Interface keys only in DS Control's own Profile, on its base slots; the sticks take only theirs.
    package static func checkInterface(_ c:Self,at prefix:String,own:Bool=false) throws {
        for (slot,action) in c.base {
            let stick = slot == "leftStick" ? Action.pad_move : slot == "rightStick" ? .pad_scroll : nil
            if let stick {
                guard action == .none || (own && action == stick) else {throw Invalid(prefix+"base."+slot,own ? L10n.t("app.config.bindings.stick.own.error"):L10n.t("app.config.bindings.stick.other.error"))}
            } else if action.interface {
                guard own,action.padKey != nil else {throw Invalid(prefix+"base."+slot,L10n.t("app.config.bindings.interface.ownOnly.error"))}
            }
        }
        for (slot,action) in c.macro where action.interface {throw Invalid(prefix+"macro."+slot,L10n.t("app.config.bindings.interface.buttonOnly.error"))}
        for (trigger,action) in c.triggers where action.interface {throw Invalid(prefix+"triggers."+trigger.key,L10n.t("app.config.bindings.interface.buttonOnly.error"))}
        if c.returnGuard.interface {throw Invalid(prefix+"returnGuard",L10n.t("app.config.bindings.interface.buttonOnly.error"))}
    }
    package static let modifierNames:[String:KeyModifiers]=["command":.primary,"shift":.shift,"option":.alt,"control":.control]
    /// One key plan: ordered `keyCodes` and a `mode`, or the older `keyCode` + `modifiers`. Omitted fields keep `start`.
    /// XP-104 (schema 2): `keys`, the key names (`["PrimaryLeft","KeyC"]`), or names per system
    /// (`{"mac":["Fn"],"win":["AltRight"]}`); this system's list is pressed and the others are kept.
    package static func keyPlan(_ value:JSON,_ path:String,over start:KeyPlan?=nil) throws -> KeyPlan {
        let fields=try object(value,path,keys:["keyCodes","keys","mode","keyCode","modifiers"])
        var keys=start?.chord,mode=start?.mode ?? .tap,others=start?.otherSystems ?? [:],source=start?.source ?? .mac
        if let value=fields["mode"] {
            guard let parsed=value.text.flatMap(KeyPlan.Mode.init) else {throw Invalid(path+".mode",L10n.t("app.config.bindings.plan.mode.error"))}
            mode=parsed
        }
        if let value=fields["keys"] {
            func names(_ value:JSON,_ path:String) throws -> [Key] {
                guard case .array(let items)=value,!items.isEmpty else {throw Invalid(path,L10n.t("app.config.bindings.plan.noKeys.error"))}
                var seen=Set<Key>(),out:[Key]=[]
                for (i,item) in items.enumerated() {
                    guard let key=item.text.flatMap(Key.init(name:)),seen.insert(key).inserted else {
                        throw Invalid(path+"[\(i)]",L10n.t("app.config.bindings.plan.keyName.error"))
                    }
                    out.append(key)
                }
                return out
            }
            if case .object(let systems)=value {
                var lists:[KeyCatalog.System:[Key]]=[:]
                for name in systems.keys.sorted() {
                    guard let system=KeyCatalog.System(rawValue:name) else {throw Invalid(path+".keys."+name,L10n.t("app.config.bindings.plan.system.error"))}
                    lists[system]=try names(systems[name]!,path+".keys."+name)
                }
                guard !lists.isEmpty else {throw Invalid(path+".keys",L10n.t("app.config.bindings.plan.noKeys.error"))}
                // This system's list; without one, the other system's, which `SystemChords` presses here.
                let here=KeyCatalog.System.current
                source=lists[here] != nil ? here:lists.keys.sorted {$0.rawValue < $1.rawValue}.first!
                keys=lists[source]
                others=lists.filter {$0.key != source}
            } else {
                keys=try names(value,path+".keys");others=[:];source = .mac
            }
        } else if let value=fields["keyCodes"] {
            guard case .array(let items)=value,!items.isEmpty else {throw Invalid(path+".keyCodes",L10n.t("app.config.bindings.plan.noKeys.error"))}
            var seen=Set<Int>();keys=[];others=[:]
            for (i,item) in items.enumerated() {
                guard case .number(let literal)=item,let n=Int(literal),keycodes.contains(n),seen.insert(n).inserted,let key=Key(macCode:n) else {
                    throw Invalid(path+".keyCodes[\(i)]",L10n.t("app.config.bindings.plan.keyCode.error"))
                }
                keys!.append(key)
            }
            source = .mac
        } else if fields["keyCode"] != nil || fields["modifiers"] != nil {
            var code=start.map(\.key),held=start?.modifiers ?? []
            if let value=fields["keyCode"] {
                guard case .number(let literal)=value,let n=Int(literal),keycodes.contains(n),let key=Key(macCode:n) else {throw Invalid(path+".keyCode",L10n.t("app.config.bindings.plan.legacyKeyCode.error"))}
                code=key
            }
            if let value=fields["modifiers"] {
                guard case .array(let items)=value else {throw Invalid(path+".modifiers",L10n.t("app.config.bindings.plan.modifiers.error"))}
                var seen=Set<String>();held=[]
                for (i,item) in items.enumerated() {
                    guard let s=item.text,let flag=modifierNames[s],seen.insert(s).inserted else {throw Invalid(path+".modifiers[\(i)]",L10n.t("app.config.bindings.plan.modifier.error"))}
                    held.formUnion(flag)
                }
            } else if start == nil {throw Invalid(path+".modifiers",L10n.t("app.config.bindings.plan.modifiers.error"))}
            keys=code.map {KeyPlan(key:$0,modifiers:held).chord};others=[:];source = .mac
        }
        guard let keys,!keys.isEmpty else {throw Invalid(path,L10n.t("app.config.bindings.plan.keyCodes.error"))}
        guard mode == .tap || keys.count == 1 else {throw Invalid(path+(fields["keys"] != nil ? ".keys":".keyCodes"),L10n.t("app.config.bindings.plan.holdSingle.error"))}
        var plan=KeyPlan(chord:keys,mode:mode,source:source)
        plan.otherSystems=others
        return plan
    }
    /// Older files: `scenes` (each key's per-app actions) fold into `apps`; `custom_key` with
    /// `recordedKeys` becomes a `binding:N` plan in Global `macros`. Nothing older is written back.
    package static func upgraded(_ value:JSON) throws -> JSON {
        guard var root=value.fields else {return value}
        var macros=root["macros"]?.fields ?? [:],apps=root["apps"]?.fields ?? [:],next=1
        func bind(_ layer:inout [String:JSON],_ prefix:String) throws {
            let recorded=layer.removeValue(forKey:"recordedKeys")?.fields ?? [:]
            for group in ["base","macro"] {
                guard var slots=layer[group]?.fields else {continue}
                for (slot,action) in slots where action.text == "custom_key" {
                    guard let plan=recorded[group]?.fields?[slot] else {throw Invalid(prefix+group+"."+slot,L10n.t("app.config.bindings.custom.unrecorded.error"))}
                    while macros["binding:\(next)"] != nil {next += 1}
                    macros["binding:\(next)"]=plan;slots[slot] = .string("binding:\(next)")
                }
                layer[group] = .object(slots)
            }
        }
        try bind(&root,"")
        // `combo:` steps behind a separate `comboKey` became `seq:` triggers that carry their own prefix.
        let globalKey=root.removeValue(forKey:"comboKey")?.text ?? "l1+l2"
        func sequences(_ layer:inout [String:JSON],_ key:String,_ path:String) throws {
            guard let triggers=layer["triggers"]?.fields else {return}
            var next:[String:JSON]=[:]
            for (text,action) in triggers {
                let name=text.hasPrefix("combo:") ? "seq:"+key+">"+text.dropFirst(6):text
                guard next.updateValue(action,forKey:name) == nil else {throw Invalid(path+"triggers."+name,L10n.t("app.config.bindings.triggers.duplicate.error"))}
            }
            layer["triggers"] = .object(next)
        }
        try sequences(&root,globalKey,"")
        for (id,value) in apps {
            guard var fields=value.fields else {continue}
            let key=fields.removeValue(forKey:"comboKey")?.text ?? globalKey
            try sequences(&fields,key,"apps.\(id).");apps[id] = .object(fields)
        }
        for (group,slots) in root.removeValue(forKey:"scenes")?.fields ?? [:] {
            for (slot,entries) in slots.fields ?? [:] {
                for (app,action) in entries.fields ?? [:] where action.text != "inherit" {
                    var fields=apps[app]?.fields ?? [:],layer=fields[group]?.fields ?? [:]
                    layer[slot]=action;fields[group] = .object(layer);apps[app] = .object(fields)
                }
            }
        }
        for (id,value) in apps {
            guard var fields=value.fields else {continue}
            try bind(&fields,"apps.\(id).");apps[id] = .object(fields)
        }
        if !macros.isEmpty {root["macros"] = .object(macros)}
        if !apps.isEmpty {root["apps"] = .object(apps)}
        return .object(root)
    }
    /// A user macro written as steps: `{"steps":[…]}`.
    package static func macroSteps(_ value:JSON,_ path:String) throws -> [MacroStep] {
        try steps(try object(value,path,keys:["steps"])["steps"] ?? .null,path+".steps")
    }
    /// Design 14: the steps a macro from the page would run, for its test button; a single key is tapped once.
    package static func testSteps(_ macro:Any) throws -> [MacroStep] {
        let id="user:test",data=try JSONSerialization.data(withJSONObject:["schemaVersion":1,"macros":[id:macro]])
        let parsed=try validated(data)
        return parsed.sequences[id] ?? parsed.macros[id].map {[.key(KeyPlan(chord:$0.chord,mode:.tap))]} ?? []
    }
    package static func steps(_ value:JSON,_ path:String) throws -> [MacroStep] {
        guard case .array(let items)=value,(1...MacroStep.maxSteps).contains(items.count) else {throw Invalid(path,L10n.t("app.config.bindings.steps.count.error", ["maxSteps": MacroStep.maxSteps]))}
        var total=0
        return try items.enumerated().map {i,item in
            let at=path+"[\(i)]"
            let fields=try object(item,at,keys:["key","delay","text","open"])
            guard fields.count == 1,let (kind,value)=fields.first else {throw Invalid(at,L10n.t("app.config.bindings.steps.kind.error"))}
            switch kind {
            case "key":
                let plan=try keyPlan(value,at+".key")
                guard plan.mode == .tap else {throw Invalid(at+".key.mode",L10n.t("app.config.bindings.steps.tapOnly.error"))}
                return .key(plan)
            case "delay":
                guard case .number(let raw)=value,let ms=Int(raw),MacroStep.delays.contains(ms) else {throw Invalid(at+".delay",L10n.t("app.config.bindings.steps.delay.error"))}
                total+=ms
                guard total <= MacroStep.maxTotalDelay else {throw Invalid(at+".delay",L10n.t("app.config.bindings.steps.totalDelay.error"))}
                return .delay(ms)
            case "text":
                guard let text=value.text,KeyTable.validText(text) else {throw Invalid(at+".text",L10n.t("app.config.bindings.steps.text.error"))}
                return .text(text)
            default:
                guard let target=value.text,KeyTable.validOpen(target) else {throw Invalid(at+".open",L10n.t("app.config.bindings.steps.open.error"))}
                return .open(target)
            }
        }
    }
    package static func object(_ plan:KeyPlan) -> [String:Any] {Dictionary(uniqueKeysWithValues:[keysField(plan)])}
    /// XP-104: how a plan's keys are written. A Mac's plan alone: the macOS key codes, `keyCodes`, as every file
    /// before Windows (schema 1), so a file without anything else stays as older Apps read it; under schema 2, or with
    /// a key a Mac does not have, the names, `keys`. A plan written on Windows, or with keys per system: the names
    /// per system (`{"win": […]}`), which tells whose keys they are.
    package static func keysField(_ plan:KeyPlan,schema:Int=writtenSchema) -> (String,Any) {
        if plan.source == .mac,plan.otherSystems.isEmpty {
            if schema == 1,let codes=plan.macCodes {return ("keyCodes",codes)}
            return ("keys",plan.chord.map(\.name))
        }
        var lists:[String:Any]=[plan.source.rawValue:plan.chord.map(\.name)]
        for (system,keys) in plan.otherSystems {lists[system.rawValue]=keys.map(\.name)}
        return ("keys",lists)
    }
    package static func object(_ step:MacroStep) -> [String:Any] {
        switch step {
        case .key(let plan):return ["key":object(plan)]
        case .delay(let ms):return ["delay":ms]
        case .text(let text):return ["text":text]
        case .open(let target):return ["open":target]
        }
    }
    /// R1 over Global and over every app as it takes effect.
    package static func check(_ global:Self) throws {
        var conflicts:[Bindings.Conflict]=[]
        for (id,value) in [(nil,global)]+global.apps.sorted(by:{$0.key<$1.key}).map({($0.key as String?,$0.value)}) {
            let prefix=id.map {"apps.\($0)."} ?? ""
            let shared=id == nil ? []:global.bindings
            let bindings=value.bindings.map {shared.contains($0) ? $0:.init(trigger:$0.trigger,effect:$0.effect,path:prefix+$0.path)}
            conflicts+=Bindings.conflicts(bindings,scope:id)
        }
        if !conflicts.isEmpty {throw Bindings.Rejection(conflicts:conflicts)}
        try checkTriggerReferences(global)   // CFG-TRIGGER: uses name effects of the library
    }
    /// Physical keys a plan may press, modifiers (54–63, Fn included) among them.
    package static let keycodes=Set(Array(0...51)+Array(53...65)+[67,69]+Array(71...76)+Array(78...107)+Array(109...111)+Array(113...126))
    /// Inputs that act on release (or at a deadline), so a held plan could never be let go in time.
    package static let baseHoldUnsupported:Set<String>=["l1","r1","l3","r3","options","home","touchpad"]
    /// R12: hold-to-talk needs a press and a release the runtime can watch: the touchpad hold, or a button whose hold the engine keeps.
    package static func holdsDictation(_ group:String,_ slot:String) -> Bool {
        if group == "base" && slot == "touchpadHold" {return true}
        let buttons=Set(PadButton.allCases.map(PadButton.slot))
        return buttons.contains(slot) && !(group == "base" ? baseHoldUnsupported:macroHoldUnsupported).contains(slot)
    }
    package static let macroHoldUnsupported:Set<String>=["r3"]
}
