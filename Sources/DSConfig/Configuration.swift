import DSBase
import Foundation

/// The only startup commit point. A failed candidate never escapes this value.
///
/// CFG-CORE: this file holds only what every domain shares — the stored fields (Swift can't add stored properties in
/// an extension, so each domain's block is declared here once), the domain tables (`parameterSpecs`, `blocks`), and
/// resolve / validate / write. Each domain's types, parsing and labels are in its own `Configuration+<领域>.swift`:
///   Bindings 键位和手势 · Input 输入 · Haptics 音圈 · Triggers 扳机 · Light 灯 · Reminders 提醒 · Wheel 技能轮 ·
///   Dictation 听写 · Appearance 外观 · Local (local.json); shared: JSON (reader, errors), Blocks, Parameters, Catalog.
package struct Configuration: Equatable {
    package var base:[String:Action]
    package var macro:[String:Action]
    package var macros:[String:KeyPlan]
    /// User macros written as steps (R5). A user macro is either here or a single key in `macros`.
    package var sequences:[String:[MacroStep]]=[:]
    /// What the Enter guard sends once confirmed (R6). `.return` is the original guarded Return.
    package var returnGuard:Action = .return
    /// The single key an action sends, if it is one: keys, shortcuts and single-key macros.
    package func keyPlan(_ action:Action) -> KeyPlan? {
        if let key=action.key {let (main,held)=KeyTable.chord(for:key) {let plan=self.macros["cmd_grave"]!;return (plan.key,plan.modifiers)};return KeyPlan(key:main,modifiers:held)}
        return plan(of:action)
    }
    /// An action's own key plan. The voice actions send theirs through the voice path, never as a plain key.
    package func plan(of action:Action) -> KeyPlan? {action == .dictation || action == .dictation_toggle ? nil:macros[action.rawValue]}
    /// Voice input: the two dictation actions, or a tap of the same keys as `dictation_toggle` bound by hand.
    package func dictates(_ action:Action) -> Bool {
        if action.dictates {return true}
        guard let plan=plan(of:action),plan.mode == .tap,let keys=plan.keys(),!keys.isEmpty else {return false}
        return keys == macros["dictation_toggle"]?.keys()
    }
    package var parameters=Parameters()
    package var slashText=" /",atText=" @"
    /// Defaults: holding the combo key (L1+L2) makes a media and screenshot layer; each key fires at once and repeats.
    /// TSK-PAD-NATIVE (maintainer 2026-11-23): DS Control's own Profile, chosen like any app's while one of its pages
    /// can be driven (`InputCoordinator.pad`). It only sets the interface keys (spec §4.2); every other slot, combo
    /// and setting follows Global, as in any other app's Profile.
    package static let selfApp="com.lunar13737.ds-control"
    package static let selfDefaultsJSON=#"{"base":{"cross":"pad_confirm","circle":"pad_back","triangle":"pad_primary","options":"pad_options","l1":"pad_prevTab","r1":"pad_nextTab","l2":"pad_prevSection","r2":"pad_nextSection","home":"pad_home","up":"pad_up","down":"pad_down","left":"pad_left","right":"pad_right","leftStick":"pad_move","rightStick":"pad_scroll"}}"#
    /// DS Control's Profile before the user changes anything: this Global plus the shipped interface keys.
    package var selfDefaults:Configuration {appStart(Self.selfApp)}
    /// Where an app's saved fields start from: Global, and for DS Control Global with its interface keys on top.
    package func appStart(_ id:String) -> Configuration {
        guard id == Self.selfApp,var parser=try? Parser(Data(Self.selfDefaultsJSON.utf8)),case .object(let fields)? = try? parser.parse(),
              let start=try? Self.overlay(fields,onto:self,app:true) else {return self}
        return start
    }
    package var triggers:[Bindings.Trigger:Action]=[
        "up":.volume_up,"down":.volume_down,"left":.media_prev,"right":.media_next,
        "cross":.media_play,"circle":.volume_mute,"square":.screenshot_area,"triangle":.screenshot_full,
    ].reduce(into:[:]) {$0[Bindings.Trigger(.seq,[$1.key],after:["l1","l2"])]=$1.value}.merging(Configuration.factoryBuiltIn) {$1}
    /// FACTORY (maintainer 12-08): the important system functions each have a factory shortcut, in every configuration
    /// that does not set the same input itself. A user's own binding that overlaps one wins: the default steps aside
    /// (`yieldFactoryShortcuts`), so no saved file stops validating when one is added.
    ///   touchpad twice → 语音输入 (toggle) · both sticks held → 虚拟键盘. 手柄锁 (R3 → R2), 摇杆锁, PS held (the App),
    ///   L1 twice (直达点击) and L2 + R2 to the end (装备栏) are the system gestures (`Input.defaultGestures`).
    package static let factoryBuiltIn:[Bindings.Trigger:Action]=[
        Bindings.Trigger(.double,["touchpad"]):.dictation_toggle,
        Bindings.Trigger("hold:l3+r3")!:.keyboard_toggle,
    ]
    /// Every factory shortcut, as the 键位 page and `dsctl` mark them: the built-in ones, and those that are not in every configuration:
    /// - L1 + △ → 多机切换 (the L1 layer's △, `macro.triangle`). No second one on Create + Options: as a chord it made
    ///   every Options (Tab) and Create (⇧Tab) press wait for the chord window, and held it is long-press Options (Esc).
    /// - R1 twice → 随手记, which stays in the new-install seed (`ShippedConfiguration`): built in, it would make every R1
    ///   press (the app switcher's key) wait for the double window in configurations that never had it.
    /// - L1 and R1 together → AIDA, in the seed too, and for the same reason: L1 is never held back by it (`TriggerStage`),
    ///   but R1 waits for the chord window; where R1 twice is bound it waits anyway.
    /// - L1 twice → 直达点击 (NAMES 12-09): marking only. It is the system gesture `input.gestures` already binds
    ///   (`Input.webHintsDefault`), so it is not in `factoryBuiltIn` and never in `triggers`.
    package static let factoryShortcuts:[Bindings.Trigger:Action]=factoryBuiltIn.merging([
        Bindings.Trigger(.seq,["triangle"],after:["l1"]):.handoff,
        Bindings.Trigger(.double,["r1"]):.memo_record,
        Bindings.Trigger(.chord,["l1","r1"]):.aida_toggle,
        Bindings.Trigger(.double,["l1"]):.system_webHints,
    ]) {$1}
    /// L1 + R1 → AIDA for a configuration from before AIDA (0.6.0), which never got the seed's; nil when it is not to be added.
    /// Only where R1 twice is bound: R1 waits there already, so nothing gets slower. The user's own word stands: an L1 + R1
    /// combo of any kind, another way to AIDA, or a combo it clashes with. One deleted earlier is in the trash or in `past`
    /// (the versions the history keeps).
    package func addingAidaShortcut(past:[[String:Any]]=[]) -> Configuration? {
        let chord=Bindings.Trigger(.chord,["l1","r1"])
        guard let twice=triggers[Bindings.Trigger(.double,["r1"])],twice != .none,triggers[chord] == nil,trash[chord.key] == nil,
              !triggers.values.contains(.aida_toggle),
              !past.contains(where:{($0["triggers"] as? [String:Any])?[chord.key] != nil}) else {return nil}
        guard var root=(try? encoded(differencesOnly:true)).flatMap(StrictRead.object) else {return nil}
        var written=root["triggers"] as? [String:Any] ?? [:]
        written[chord.key]=Action.aida_toggle.rawValue
        root["triggers"]=written
        // Read back by the validator: the apps inherit it, and a clash in any of them leaves everything as it was.
        return (try? JSONSerialization.data(withJSONObject:root)).flatMap {try? Self.validated($0)}
    }
    /// Combos the user deleted (design 12.5), kept so they can be restored: trigger key → its Global and per-app actions.
    /// Design 14: a deleted user macro is kept here too, under `macros.user:<name>`, with its keys or its steps.
    package var trash:[String:Trashed]=[:]
    /// When each card (`base.cross`, `triggers.hold:cross`) was last edited, in Unix seconds. Only the page's sort reads it.
    package var editedAt:[String:Int]=[:]
    /// Each app's effective configuration: Global overlaid with that app's thin diff. Lock and idle stay Global.
    package var apps:[String:Configuration]=[:]
    /// Apps that get the controller when in front (true), or never do although they look like games (false).
    /// Global only; apps not listed follow `HandBack.looksLikeGame`.
    package var handBack:[String:Bool]=[:]
    /// TSK-WHEEL: the skill wheel, Global only; every app's effective configuration carries the same one.
    package var wheel:[WheelSlot:WheelCell]=[:]
    // CFG-CORE: the blocks moved in from UserDefaults, command-line flags and code (Global only; see each type's file).
    package var haptics=Haptics()
    package var light=Light()
    package var triggerUses=TriggerUses()
    package var triggerEffects=TriggerEffects()   // CFG-TRIGGER
    package var dictation=Dictation()
    package var appearance=Appearance()
    package var handBackRules=HandBackRules()
    package var input=Input()
    package var reminders=ReminderSettings()   // CFG-REMIND
    package var wheels=Wheels()   // CFG-WHEEL
    package var agent=Agent()   // PICK-AGENT
    package var theme=Theme()   // TASTE-105
    package var filter=Filter()   // FILTER
    /// Only in an app's layer: false turns the Profile off without deleting it (`apps.<id>.enabled`); Global's applies.
    package var enabled=true
    /// What an app's Profile holds, on or off (for showing and editing it).
    package func effective(for app:String?) -> Configuration {app.flatMap {apps[$0]} ?? self}
    /// An app has its own Profile and it is turned off.
    package func profileOff(_ app:String?) -> Bool {app.flatMap {apps[$0]}.map {!$0.enabled} ?? false}
    /// Design 13: Global back to the shipped default; each app's diff, the user's macros and the trash stay, and pass the
    /// same check. A trashed macro the default brings back leaves the trash.
    package func resettingGlobal() throws -> Configuration {
        // XP-103: read back with the numbers exact (StrictRead), the same on both systems.
        let kept=StrictRead.object(try encoded(differencesOnly:true)) ?? [:]
        var next=StrictRead.object(Data(Self.shippedJSON.utf8)) ?? [:]
        let shippedMacros=next["macros"] as? [String:Any] ?? [:]
        next["apps"]=kept["apps"]
        next["wheel"]=kept["wheel"]
        for block in Self.blocks {next[block.key]=kept[block.key]}   // CFG-CORE Q4: 恢复默认 leaves the moved settings alone
        next["trash"]=(kept["trash"] as? [String:Any])?.filter {!$0.key.hasPrefix("macros.") || shippedMacros[String($0.key.dropFirst(7))] == nil}
        let mine=(kept["macros"] as? [String:Any])?.filter {$0.key.hasPrefix("user:") || $0.key.hasPrefix("binding:")} ?? [:]
        next["macros"]=shippedMacros.merging(mine) {shipped,_ in shipped}
        return try Self.validated(JSONSerialization.data(withJSONObject:next.compactMapValues {$0}))
    }

    // MARK: Domain tables (D1: the domains are listed here once; a domain adds fields, names and rows in its own file)

    /// Who registers entries in `parameters`.
    @PerLanguage package static var parameterSpecs:[ParameterSpec]=inputParameters+reminderParameters+triggerParameters
    /// One top-level block a domain owns.
    package struct Block {
        package let key:String
        package let parse:(JSON,inout Configuration) throws -> Void
        /// Every field (reference nil), or only those that differ from the reference.
        package let write:(Configuration,Configuration?) -> [String:Any]
        package let rows:() -> [[String:Any]]
        package var settings:[[String:Any]] {rows()}
        package init<B:ConfigurationBlock>(_ path:WritableKeyPath<Configuration,B>) {
            key=B.key;rows={B.settings}
            parse={value,c in try c[keyPath:path].overlay(value,at:B.key)}
            write={c,reference in c[keyPath:path].object(differingFrom:reference?[keyPath:path])}
        }
    }
    /// The blocks, in the order they are read after `parameters`. Global only (D5): none is an app section.
    package static let blocks:[Block]=[.init(\.haptics),.init(\.light),.init(\.triggerEffects),.init(\.triggerUses),.init(\.dictation),.init(\.appearance),.init(\.handBackRules),.init(\.input),.init(\.reminders),.wheels,.init(\.agent),.theme,.filter]
    /// Every key `config.json` may have at its top.
    package static var rootKeys:Set<String> {
        Set(["schemaVersion","base","macro","macros","parameters","slashText","atText","triggers","returnGuard","apps","handBack","wheel"]+localKeys+recordKeys+blocks.map(\.key))
    }
    /// AC-COVER B1 (supplement §四 2): what DS Control records about a save (`writtenBy`: the build that wrote the
    /// file). Checked and then ignored: not part of the configuration, its version or any change. Only recorded:
    /// nothing reads it to behave differently.
    package static let recordKeys=["writtenBy"]
    /// Global as shipped, with DS Control's own Profile always present (like a loaded file's).
    package static let builtIn:Self = {var c=shippedGlobal;c.apps[selfApp]=c.selfDefaults;return c}()
    package static let shippedGlobal:Self = .init(
        base:["cross":.mouse_left,"circle":.mouse_right,"square":.shift_return,"triangle":.backspace,
              "create":.shift_tab,"options":.tab,"optionsHold":.escape,"l1":.cmd_grave,"r1":.cmd_tab,"l3":.mouse_middle,
              "up":.arrow_up,"down":.arrow_down,"left":.arrow_left,"right":.arrow_right,
              "l2":.none,"r2":.none,"r3":.none,"home":.none,"touchpad":.space,"touchpadHold":.dictation,
              // What the sticks do besides their usual job (cursor, scroll); only DS Control's Profile sets them.
              "leftStick":.none,"rightStick":.none],
        macro:["cross":.paste,"circle":.cut,"square":.copy,"triangle":.handoff,"create":.selectAll,
               "options":.save,"l3":.none,"up":.interrupt,"down":.none,"left":.undo,"right":.redo,"r1":.slash,
               "r2":.at,"r3":.reset,"rightStickUp":.zoomIn,"rightStickDown":.zoomOut],
        macros:defaultMacros)
    package struct Resolution {
        package let configuration:Configuration
        package let diagnostics:[String]
        package let path:String?
        /// Why the file was not read (the diagnostic without "using the default"), nil when it was.
        package var error:String? = nil
    }
    package static let startup = resolve(arguments:launchArguments)
    package static func fieldErrors(_ error:Error) -> [[String:String]] {
        if let rejection=error as? Bindings.Rejection {
            // A side that is a binding in the file is marked at its path; a built-in or a prefix claim has none.
            func written(_ path:String) -> Bool {["base.","macro.","triggers.","input.gestures."].contains {path.hasPrefix($0)}}
            return rejection.conflicts.flatMap {conflict in
                [conflict.a,conflict.b].map {["path":written($0.path) ? "$."+$0.path:"$","message":conflict.description]}
            }
        }
        guard let invalid=error as? Invalid else {return [["path":"$","message":L10n.t("app.config.core.unreadable.error")]]}
        var allowed=Set(["$","schemaVersion","base","macro","macros","parameters","slashText","atText"])
        for (group,fields) in [("base",builtIn.base.keys.sorted()),("macro",builtIn.macro.keys.sorted()),
                               ("parameters",bounds.keys.sorted()+Parameters().switches.keys.sorted())] {
            allowed.formUnion(fields.map {group+"."+$0})
        }
        let id=String(invalid.field.dropFirst("macros.".count).prefix(while:{$0 != "."}))
        if invalid.field.hasPrefix("macros."),builtIn.macros[id] != nil || Action(rawValue:id).map({if case .user = $0 {return true};if case .binding = $0 {return true};return false}) == true {
            allowed.formUnion(["macros."+id,"macros."+id+".keyCodes","macros."+id+".mode","macros."+id+".keyCode","macros."+id+".modifiers","macros."+id+".keys"])
            allowed.formUnion((0..<Self.keycodes.count).map {"macros."+id+".keyCodes[\($0)]"})
            allowed.formUnion((0..<KeyCatalog.rows.count).map {"macros."+id+".keys[\($0)]"})   // XP-104: schema 2
            allowed.formUnion((0..<4).map {"macros."+id+".modifiers[\($0)]"})
        }
        let steps=invalid.field.hasPrefix("macros.user:") && invalid.field.contains(".steps")
        let path=steps || allowed.contains(invalid.field) || (["triggers","apps","returnGuard","handBack","wheel"]+localKeys+blocks.map(\.key)).contains(where:{invalid.field.hasPrefix($0)}) ? invalid.field:"$"
        return [["path":path=="$" ? "$":"$."+path,"message":String(invalid.reason.prefix(512))]]
    }
    package static let cliNames = ["--cursor-speed":"cursorSpeed","--scroll-speed":"scrollSpeed",
        "--touchpad-sensitivity":"touchpadSensitivity","--touchpad-deadzone":"touchpadDeadzone","--touchpad-acceleration":"touchpadAcceleration","--touchpad-hold-threshold":"touchpadHoldThreshold"]
    package struct CLI {
        package var path:String?;package var numbers:[String:Double]=[:];package var invert=false
        package init(path:String?=nil,numbers:[String:Double]=[:],invert:Bool=false) {self.path=path;self.numbers=numbers;self.invert=invert}
    }
    package static func cli(_ args:[String]) throws -> CLI {
        var result=CLI(),seen=Set<String>(),i=0
        while i<args.count {
            let flag=args[i];i += 1
            guard flag == "--config" || flag == "--invert-scroll" || cliNames[flag] != nil else {continue}
            guard seen.insert(flag).inserted else {throw Invalid(flag,L10n.t("app.config.core.cli.duplicate.error"))}
            if flag == "--invert-scroll" {result.invert=true;continue}
            guard i<args.count,!args[i].hasPrefix("--"),!args[i].isEmpty else {throw Invalid(flag,L10n.t("app.config.core.cli.missing.error"))}
            let value=args[i];i += 1
            if flag == "--config" {result.path=value}
            else {
                let name=cliNames[flag]!
                guard let v=Double(value),v.isFinite,bounds[name]!.contains(v) else {throw Invalid(flag,L10n.t("app.config.core.cli.range.error", span(bounds[name]!)))}
                result.numbers[name]=v
            }
        }
        return result
    }
    package static func startupOverrides(_ arguments:[String]) -> [[String:Any]] {
        guard let options=try? cli(arguments) else {return []}
        var values=options.numbers.keys.sorted().map {["path":"parameters."+$0,"value":options.numbers[$0]!] as [String:Any]}
        if options.invert {values.append(["path":"parameters.invertScroll","value":true])}
        values+=launchOverrides(arguments).map {["path":$0.0.path,"value":$0.1]}   // CFG-CORE: the moved flags
        return values
    }
    package static func resolve(data:Data,arguments:[String]=[]) -> Resolution {
        do {return .init(configuration:try candidate(data,cli:cli(arguments)),diagnostics:[],path:nil)}
        catch {return fallback(error,path:nil)}
    }
    /// Shared by startup, the editor, and file reload. Never silently falls back.
    package static func validated(_ data:Data, complete:Bool=false) throws -> Self {
        let result=try candidate(data,cli:CLI())
        if complete {
            let supplied=try JSONSerialization.jsonObject(with:data) as! [String:Any]
            let full=result.object()
            let optional=Set(["triggers","apps","returnGuard","handBack","wheel"]+localKeys+blocks.map(\.key))
            guard Set(supplied.keys).subtracting(optional)==Set(full.keys).subtracting(optional) else {throw Invalid("$",L10n.t("app.config.core.complete.root.error"))}
            for name in ["base","macro","macros","parameters"] {
                guard let fields=supplied[name] as? [String:Any],let expected=full[name] as? [String:Any],
                      Set(fields.keys)==Set(expected.keys) else {throw Invalid(name,L10n.t("app.config.core.complete.fields.error"))}
                if name == "macros" {
                    for (id,value) in fields {
                        guard let plan=value as? [String:Any],Set(plan.keys)==["steps"] ||
                              Set(plan.keys).isSuperset(of:["keyCodes"]) && Set(plan.keys).isSubset(of:["keyCodes","mode"]) ||
                              Set(plan.keys).isSuperset(of:["keys"]) && Set(plan.keys).isSubset(of:["keys","mode"]) else {
                            throw Invalid("macros."+id,L10n.t("app.config.core.complete.macro.error"))
                        }
                    }
                }
            }
        }
        return result
    }
    package func object(differencesOnly:Bool=false,schema:Int=Self.writtenSchema) -> [String:Any] {
        object(relativeTo:differencesOnly ? .builtIn:nil,schema:schema)
    }
    /// Full when `reference` is nil; otherwise only what differs from it (built-in defaults, or Global for an app).
    /// XP-104: `schema` 2 writes the key names and the new action names (`SchemaV2`); 1 is what the App writes today.
    package func object(relativeTo reference:Configuration?,schema:Int=Self.writtenSchema) -> [String:Any] {
        let root=objectV1(relativeTo:reference,schema:schema)
        return schema == 2 ? SchemaV2.renamedForWriting(root):root
    }
    private func objectV1(relativeTo reference:Configuration?,schema:Int) -> [String:Any] {
        let differencesOnly=reference != nil,reference=reference ?? .builtIn
        var root:[String:Any] = ["schemaVersion":schema]
        for (name,values,defaults) in [("base",base,reference.base),("macro",macro,reference.macro)] {
            let fields=values.filter {!differencesOnly || defaults[$0.key] != $0.value}.mapValues(\.rawValue)
            if !fields.isEmpty {root[name]=fields}
        }
        var plans:[String:Any]=[:]
        for (id,plan) in macros {
            var fields:[String:Any]=[:]
            if !differencesOnly || plan.chord != reference.macros[id]?.chord || plan.otherSystems != reference.macros[id]?.otherSystems || plan.source != reference.macros[id]?.source {
                let (field,value)=Self.keysField(plan,schema:schema);fields[field]=value
            }
            if !differencesOnly || plan.mode != reference.macros[id]?.mode {fields["mode"]=plan.mode.rawValue}
            if !fields.isEmpty {plans[id]=fields}
        }
        for (id,steps) in sequences {plans[id]=["steps":steps.map(Self.object)]}
        if !plans.isEmpty {root["macros"]=plans}
        var numbers:[String:Any]=parameters.numbers.filter {!differencesOnly || reference.parameters.numbers[$0.key] != $0.value}
        for (name,value) in parameters.switches where !differencesOnly || reference.parameters.switches[name] != value {numbers[name]=value}
        if !numbers.isEmpty {root["parameters"]=numbers}
        if !differencesOnly || slashText != reference.slashText {root["slashText"]=slashText}
        if !differencesOnly || atText != reference.atText {root["atText"]=atText}
        var written=Dictionary(uniqueKeysWithValues:triggers.filter {!differencesOnly || reference.triggers[$0.key] != $0.value}.map {($0.key.key,$0.value.rawValue)})
        for trigger in reference.triggers.keys where differencesOnly && triggers[trigger] == nil {written[trigger.key]=Action.none.rawValue}
        if !written.isEmpty {root["triggers"]=written}
        Self.writeCards(self,into:&root,schema:schema)
        if !differencesOnly || returnGuard != reference.returnGuard {root["returnGuard"]=returnGuard.rawValue}
        if !handBack.isEmpty {root["handBack"]=handBack}
        if !wheel.isEmpty {root["wheel"]=Self.object(wheel)}
        for block in Self.blocks {
            let fields=block.write(self,differencesOnly ? reference:nil)
            if !fields.isEmpty {root[block.key]=fields}
        }
        var profiles:[String:Any]=[:]
        for (id,app) in apps {
            var fields=app.objectV1(relativeTo:appStart(id),schema:schema).filter {Self.appSections.contains($0.key)}
            if id == Self.selfApp && fields.isEmpty {continue}   // DS Control's untouched defaults stay unwritten
            if !app.enabled {fields["enabled"]=false}
            profiles[id]=fields
        }
        if !profiles.isEmpty {root["apps"]=profiles}
        return root
    }
    /// `local: false` leaves out what belongs in `local.json` (`localKeys`): the shareable file.
    /// `writtenBy`: the build saving the file (the App's own writes), recorded at the top.
    package func encoded(differencesOnly:Bool=false,local:Bool=true,writtenBy:String?=nil,schema:Int=Self.writtenSchema) throws -> Data {
        var root=object(differencesOnly:differencesOnly,schema:schema)
        if !local {for key in Self.localKeys {root[key]=nil}}
        if let writtenBy {root["writtenBy"]=writtenBy}
        return try JSONSerialization.data(withJSONObject:root,options:[.sortedKeys,.prettyPrinted])
    }
    package static func resolve(arguments:[String],home:String?=nil,
                        cwd:String=Paths.currentFolder,
                        readBytes:Files.Reader = Files.systemRead) -> Resolution {
        var path:String?
        do {
            let options=try cli(arguments)
            let selected=options.path ?? AppFolders.configuration(home:home) + "/config.json"
            let expanded=selected.hasPrefix("~/") ? (home ?? FileManager.default.homeDirectoryForCurrentUser.path) + String(selected.dropFirst()):selected
            path=URL(fileURLWithPath:expanded,relativeTo:URL(fileURLWithPath:cwd,isDirectory:true)).standardizedFileURL.path
            let data=try read(path!,optional:options.path == nil,readBytes:readBytes)
            // CFG-CORE: the cards kept in local.json beside it.
            let local=try localRoot(read(URL(fileURLWithPath:path!).deletingLastPathComponent().appendingPathComponent(localFile).path,optional:true,readBytes:readBytes))
            // No file yet: the shipped Global (ShippedConfiguration.swift).
            return .init(configuration:try candidate(data ?? Data(shippedJSON.utf8),cli:options).withLocal(local),diagnostics:[],path:data == nil ? nil:path)
        } catch {return fallback(error,path:path)}
    }
    package static func fallback(_ error:Error,path:String?) -> Resolution {
        .init(configuration:.builtIn,diagnostics:[L10n.t("app.config.core.fallback.error", ["path": path ?? "JSON/CLI", "error": error])],path:path,
              error:"\(error)")
    }
    package static let appSections:Set=["base","macro","triggers","returnGuard","parameters","wheels"]
    /// XP-104: the schema the App writes. Still 1: schema 2 is read, and written only when asked (`SchemaV2`).
    package static let writtenSchema=1
    /// PF-02: app keys an older file may still carry and that are read and dropped (TASTE-605's Profile theme,
    /// `apps.<id>.theme`, an id or null): no error, even for an id no theme has any more; the next write leaves them out.
    package static let droppedAppKeys:Set=["theme"]
    package static func candidate(_ data:Data?,cli:CLI) throws -> Self {
        var result=builtIn,apps:[String:[String:JSON]]=[:],off:Set<String>=[]
        if let data {
            var parser=try Parser(data)
            let root=try object(upgraded(SchemaV2.readable(parser.parse())),"$",keys:rootKeys)
            // XP-104: schema 2 is read too (its names are turned into the ones the reader knows by `SchemaV2`).
            guard case .number(let version)?=root["schemaVersion"],version == "1" || version == "2" else {throw Invalid("schemaVersion",L10n.t("app.config.core.schemaVersion.error"))}
            if let value=root["writtenBy"] {
                guard case .string(let text)=value,text.utf8.count<=200 else {throw Invalid("writtenBy",L10n.t("app.config.core.writtenBy.error"))}
            }
            for name in ["slashText","atText"] {
                if let value=root[name] {
                    guard case .string(let text)=value,(1...4).contains(text.utf8.count),
                          text.unicodeScalars.allSatisfy({(0x20...0x7e).contains($0.value)}) else {
                        throw Invalid(name,L10n.t("app.config.core.text.ascii.error"))
                    }
                    if name == "slashText" {result.slashText=text} else {result.atText=text}
                }
            }
            if let value=root["apps"] {
                guard case .object(let entries)=value,entries.count<=64 else {throw Invalid("apps",L10n.t("app.config.core.apps.shape.error"))}
                for (id,value) in entries {
                    guard AppRef.isValidKey(id,legacy:{id in (1...255).contains(id.utf8.count) && id.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0))})}) else {
                        throw Invalid("apps."+id,L10n.t("app.config.core.apps.bundle.error"))
                    }
                    var fields=try object(value,"apps."+id,keys:appSections.union(droppedAppKeys).union(["enabled"]))
                    // PF-02: an old Profile theme was a theme's id or null; any other shape was never valid and still is not.
                    for key in droppedAppKeys {
                        switch fields.removeValue(forKey:key) {
                        case nil,.null?,.string?:break
                        default:throw Invalid("apps.\(id).\(key)",L10n.t("app.config.theme.current.error"))
                        }
                    }
                    switch fields.removeValue(forKey:"enabled") {
                    case nil,.bool(true)?:break
                    case .bool(false)? where id != selfApp:off.insert(id)
                    case .bool?:throw Invalid("apps.\(id).enabled",L10n.t("app.config.core.apps.selfOff.error"))
                    default:throw Invalid("apps.\(id).enabled",L10n.t("app.config.core.apps.enabled.error"))
                    }
                    apps[id]=fields
                }
            }
            result=try overlay(root,onto:result,app:false)
            try SafetyRules.check(result)   // AC-CORE: the hard rules, right after Global (Safety.swift)
            try overlayHandBack(root,into:&result)
        }
        for (name,value) in cli.numbers {result.parameters.numbers[name]=value}
        if cli.invert {result.parameters.invertScroll=true}
        try validate(result.parameters)
        if apps[selfApp] == nil {apps[selfApp]=[:]}
        for (id,fields) in apps {
            do {result.apps[id]=try overlay(fields,onto:result.appStart(id),app:true);result.apps[id]!.enabled = !off.contains(id)}
            catch let error as Invalid {throw Invalid("apps.\(id)."+error.field,error.reason)}
        }
        try checkInterface(result,at:"")
        for (id,app) in result.apps {try checkInterface(app,at:"apps.\(id).",own:id == selfApp)}
        yieldFactoryShortcuts(&result)
        try check(result)
        return result
    }
    /// FACTORY: a factory shortcut that overlaps another binding (the user's own combo) is taken out: in Global and the
    /// apps that inherit it when the clash is in Global, else only in the app with the clash. The user's file is not touched; saved again, it says
    /// the default is off (`none`), as for any default the user took away.
    package static func yieldFactoryShortcuts(_ c:inout Self) {
        for (trigger,action) in factoryBuiltIn.sorted(by:{$0.key.key<$1.key.key}) where c.triggers[trigger] == action {
            let mine="triggers."+trigger.key
            func clashes(_ config:Self) -> Bool {
                config.triggers[trigger] == action && config.bindings.contains {$0.path != mine && Bindings.overlaps($0.trigger,trigger)}
            }
            if clashes(c) {
                c.triggers[trigger]=nil
                for id in c.apps.keys where c.apps[id]!.triggers[trigger] == action {c.apps[id]!.triggers[trigger]=nil}
            } else {
                for id in c.apps.keys.sorted() where clashes(c.apps[id]!) {c.apps[id]!.triggers[trigger]=nil}
            }
        }
    }
    /// Applies the fields present in `root` onto `start`. Global starts from built-in defaults; an app starts from Global.
    /// The order is the one the file was always read in, so the first error reported stays the same.
    package static func overlay(_ root:[String:JSON],onto start:Self,app:Bool) throws -> Self {
        var result=start
        result.apps=[:]
        try overlayLayers(root,into:&result)              // 键位和手势: base, macro, macros, triggers
        try overlayCards(root,into:&result,app:app)       // Local: trash, editedAt
        try overlayWheel(root,into:&result,app:app)       // 技能轮
        try overlayGuard(root,into:&result)               // returnGuard and the checks every action shares
        try overlayParameters(root,into:&result,app:app)  // every domain's parameters
        for block in blocks {if let value=root[block.key] {try block.parse(value,&result)}}
        return result
    }
}
