import Foundation

/// CFG-CORE · 技能轮 (WHEEL): the `wheel` block (the main wheel's Global droplets) and, since CFG-WHEEL, the `wheels`
/// block: every wheel's settings (how it opens and confirms, which sticks pick, 4 / 6 / 8 places, 1–3 levels, timing,
/// look) and the other wheels' droplets. An app's Profile may replace droplets (`apps.<id>.wheels.<name>.cells`, a thin
/// diff per place); everything else about a wheel is Global.
///
/// The main wheel's Global droplets stay in the top-level `wheel` key, so every file written before keeps its bytes;
/// `wheels.main.cells` is read too (not both). `wheels.main.cells` always mirrors `wheel`, so the rest of the app asks
/// `wheels.cells(name)` for any wheel.
extension Configuration {
    package struct Wheels: Equatable {
        /// `triggers`: L2+R2 to the end (the shipped gesture, `WheelOpenGesture`); `gesture`: only by name, from a
        /// recorded system gesture `system_wheel:<name>` (CFG-INPUT) or anything else calling `SkillWheel.open(name)`.
        package enum Open: String, CaseIterable { case triggers, gesture }
        /// `release`: letting go of a trigger runs the pick (as shipped). `click`: the wheel stays once the triggers are
        /// let go and closes itself after `clickTimeout`; pressing the stick in use also runs or opens a folder.
        package enum Confirm: String, CaseIterable { case release, click }
        /// The button that runs the highlighted droplet (or opens its folder) while the wheel is open, in either confirm
        /// mode (maintainer 2026-11-25). ○ cancels, unless ○ is the confirm key: then ✕ cancels.
        package enum ConfirmKey: String, CaseIterable {
            case cross, square, triangle, circle, l1, r1
            package var button: PadButton {
                switch self { case .cross: .cross; case .square: .square; case .triangle: .triangle; case .circle: .circle; case .l1: .l1; case .r1: .r1 }
            }
            package var cancel: PadButton { self == .circle ? .cross : .circle }
        }
        package enum Sticks: String, CaseIterable { case both, left, right }
        /// Droplet names: under the picked one only (as shipped), under all, or never.
        package enum Labels: String, CaseIterable { case selected, always, none }
        package enum Position: String, CaseIterable { case cursor, center }

        package struct Timing: Equatable {
            /// Stick length that picks; under `noneUnder` nothing is picked (and the centre counts as rest).
            package var pickAt = 0.5, noneUnder = 0.3
            /// Seconds resting on a folder before it opens (release mode), in the centre before going back a level.
            package var folderAfter = 0.3, backAfter = 0.2
            /// Click mode: seconds with the triggers let go and nothing touched before the wheel cancels itself.
            package var clickTimeout = 10.0
        }
        package struct Look: Equatable {
            /// `#rrggbb`; nil keeps the shipped near-white.
            package var color: String?
            package var opacity = 1.0, size = 1.0, border = 1.0
            package var labels = Labels.selected
            package var position = Position.cursor
            package init(color: String? = nil, opacity: Double = 1.0, size: Double = 1.0, border: Double = 1.0, labels: Labels = Labels.selected, position: Position = Position.cursor) { self.color = color; self.opacity = opacity; self.size = size; self.border = border; self.labels = labels; self.position = position }
        }
        package struct Spec: Equatable {
            /// What the page calls it (1–20 characters; nil: its name, 主轮 for main). The name itself never changes, so
            /// `system_wheel:<name>` bindings keep working through a rename (maintainer 2026-11-25).
            package var title: String?
            package var open = Open.gesture
            package var confirm = Confirm.release
            package var confirmKey = ConfirmKey.cross
            /// Maintainer 2026-11-23: 「选择的时候，左右摇杆都可以选」— the one default that changes.
            package var sticks = Sticks.both
            package var slots = 6
            /// Levels: 1 = no folders, 2 = folders on the first level (as shipped), 3 = a folder may hold folders.
            package var depth = 2
            package var timing = Timing()
            package var look = Look()
            package var cells: [WheelSlot: WheelCell] = [:]
            package var places: [WheelSlot] { WheelSlot.layout(slots) }
            package init(title: String? = nil, open: Open = Open.gesture, confirm: Confirm = Confirm.release, confirmKey: ConfirmKey = ConfirmKey.cross, sticks: Sticks = Sticks.both, slots: Int = 6, depth: Int = 2, timing: Timing = Timing(), look: Look = Look(), cells: [WheelSlot: WheelCell] = [:]) { self.title = title; self.open = open; self.confirm = confirm; self.confirmKey = confirmKey; self.sticks = sticks; self.slots = slots; self.depth = depth; self.timing = timing; self.look = look; self.cells = cells }
        }

        package static let main = "main", maxWheels = 8
        /// The bounds of every number (design 2.1: out of range rejects the whole file).
        package static let bounds: [String: ClosedRange<Double>] = [
            "timing.pickAt": 0.2...0.95, "timing.noneUnder": 0.05...0.9, "timing.folderAfter": 0.1...3,
            "timing.backAfter": 0.1...3, "timing.clickTimeout": 2...60,
            "look.opacity": 0.3...1, "look.size": 0.6...1.4, "look.border": 0...4,
        ]
        package static let depths = 1...3

        package var specs: [String: Spec] = [main: Spec(open: .triggers)]
        package init() {}
        /// Only the main wheel's droplets set (tests and the old call shape).
        package init(main cells: [WheelSlot: WheelCell]) { specs[Self.main]!.cells = cells }

        package func spec(_ name: String) -> Spec? { specs[name] }
        package func cells(_ name: String) -> [WheelSlot: WheelCell] { specs[name]?.cells ?? [:] }
        /// The wheel L2+R2 opens (at most one).
        package var opener: String? { specs.filter { $0.value.open == .triggers }.keys.sorted().first }
    }

    package static func overlayWheel(_ root:[String:JSON],into result:inout Self,app:Bool) throws {
        if root["wheel"] != nil,app {throw Invalid("wheel",L10n.t("app.config.wheel.legacy.globalOnly.error"))}
        if let value=root["wheels"] {
            if app {try overlayAppWheels(value,into:&result)} else {try overlayGlobalWheels(value,into:&result,legacy:root["wheel"] != nil)}
        }
        if !app,let value=root["wheel"] {
            let main=result.wheels.specs[Wheels.main]!
            result.wheels.specs[Wheels.main]!.cells=try wheelCells(value,"wheel",places:main.places,levels:main.depth)
        }
        for (name,spec) in result.wheels.specs.sorted(by:{$0.key<$1.key}) where name != Wheels.main {
            try checkWheelActions(spec.cells,"wheels.\(name).cells",result)
        }
        // `wheel` mirrors the main wheel's droplets (an app's own included), so the shared action checks see them.
        result.wheel=result.wheels.cells(Wheels.main)
    }

    private static func overlayGlobalWheels(_ value:JSON,into result:inout Self,legacy:Bool) throws {
        guard case .object(let entries)=value else {throw Invalid("wheels",L10n.t("app.config.wheel.wheels.shape.error"))}
        guard entries.count<=Wheels.maxWheels else {throw Invalid("wheels",L10n.t("app.config.wheel.wheels.limit.error", ["maxWheels": Wheels.maxWheels]))}
        for name in entries.keys.sorted() {
            let at="wheels."+name
            guard validWheelName(name) else {throw Invalid(at,L10n.t("app.config.wheel.wheels.name.error"))}
            let f=try object(entries[name]!,at,keys:["title","open","confirm","confirmKey","sticks","slots","depth","timing","look","cells"])
            var spec=result.wheels.specs[name] ?? Wheels.Spec()
            if let v=f["title"] {
                guard let text=v.text,(1...20).contains(text.count),text==text.trimmingCharacters(in:.whitespacesAndNewlines) else {throw Invalid(at+".title",L10n.t("app.config.wheel.wheels.title.error"))}
                spec.title=text
            }
            if let v=f["open"] {spec.open=try choice(v,at+".open",Wheels.Open.self)}
            if let v=f["confirm"] {spec.confirm=try choice(v,at+".confirm",Wheels.Confirm.self)}
            if let v=f["confirmKey"] {spec.confirmKey=try choice(v,at+".confirmKey",Wheels.ConfirmKey.self)}
            if let v=f["sticks"] {spec.sticks=try choice(v,at+".sticks",Wheels.Sticks.self)}
            if let v=f["slots"] {
                let n=Int(try number(v,at+".slots",4...8,integer:true))
                guard WheelSlot.counts.contains(n) else {throw Invalid(at+".slots",L10n.t("app.config.wheel.wheels.slots.error"))}
                spec.slots=n
            }
            if let v=f["depth"] {spec.depth=Int(try number(v,at+".depth",Double(Wheels.depths.lowerBound)...Double(Wheels.depths.upperBound),integer:true))}
            if let v=f["timing"] {
                let t=try object(v,at+".timing",keys:["pickAt","noneUnder","folderAfter","backAfter","clickTimeout"])
                func read(_ key:String,_ into:inout Double) throws {if let v=t[key] {into=try number(v,at+".timing."+key,Wheels.bounds["timing."+key]!)}}
                try read("pickAt",&spec.timing.pickAt);try read("noneUnder",&spec.timing.noneUnder)
                try read("folderAfter",&spec.timing.folderAfter);try read("backAfter",&spec.timing.backAfter)
                try read("clickTimeout",&spec.timing.clickTimeout)
                guard spec.timing.noneUnder<spec.timing.pickAt else {throw Invalid(at+".timing.noneUnder",L10n.t("app.config.wheel.wheels.timing.error"))}
            }
            if let v=f["look"] {
                let l=try object(v,at+".look",keys:["color","opacity","size","border","labels","position"])
                if let v=l["color"] {
                    guard let text=v.text,text.range(of:"^#[0-9a-f]{6}$",options:.regularExpression) != nil else {throw Invalid(at+".look.color",L10n.t("app.config.wheel.wheels.color.error"))}
                    spec.look.color=text
                }
                if let v=l["opacity"] {spec.look.opacity=try number(v,at+".look.opacity",Wheels.bounds["look.opacity"]!)}
                if let v=l["size"] {spec.look.size=try number(v,at+".look.size",Wheels.bounds["look.size"]!)}
                if let v=l["border"] {spec.look.border=try number(v,at+".look.border",Wheels.bounds["look.border"]!)}
                if let v=l["labels"] {spec.look.labels=try choice(v,at+".look.labels",Wheels.Labels.self)}
                if let v=l["position"] {spec.look.position=try choice(v,at+".look.position",Wheels.Position.self)}
            }
            if let v=f["cells"] {
                guard !(name == Wheels.main && legacy) else {throw Invalid(at+".cells",L10n.t("app.config.wheel.wheels.mainCells.error"))}
                spec.cells=try wheelCells(v,at+".cells",places:spec.places,levels:spec.depth)
            } else {
                // Places and levels changed: droplets that no longer fit are an error, not silently dropped.
                try checkFits(spec.cells,at+".cells",places:spec.places,levels:spec.depth)
            }
            result.wheels.specs[name]=spec
        }
        guard result.wheels.specs.values.filter({$0.open == .triggers}).count<=1 else {throw Invalid("wheels",L10n.t("app.config.wheel.wheels.triggersOnce.error"))}
    }

    /// An app replaces droplets of wheels Global has, place by place; a folder is replaced whole.
    private static func overlayAppWheels(_ value:JSON,into result:inout Self) throws {
        for (name,value) in try object(value,"wheels",keys:Set(result.wheels.specs.keys)) {
            let at="wheels."+name,spec=result.wheels.specs[name]!
            let f=try object(value,at,keys:["cells"])
            guard let cells=f["cells"] else {continue}
            let own=try wheelCells(cells,at+".cells",places:spec.places,levels:spec.depth)
            result.wheels.specs[name]!.cells.merge(own) {$1}
        }
    }

    package static func validWheelName(_ name:String) -> Bool {name.range(of:"^[a-z][a-z0-9-]{0,23}$",options:.regularExpression) != nil}
    private static func choice<T:RawRepresentable & CaseIterable>(_ value:JSON,_ path:String,_ type:T.Type) throws -> T where T.RawValue == String {
        guard let text=value.text,let v=T(rawValue:text) else {throw Invalid(path,L10n.t("app.config.wheel.wheels.choice.error",["options":T.allCases.map(\.rawValue).joined(separator:" / ")]))}
        return v
    }
    private static func checkFits(_ cells:[WheelSlot:WheelCell],_ path:String,places:[WheelSlot],levels:Int) throws {
        for (slot,cell) in cells {
            guard places.contains(slot) else {throw Invalid(path+"."+slot.rawValue,L10n.t("app.config.wheel.cells.place.error"))}
            if case .folder(let inner)=cell.content {
                guard levels>1 else {throw Invalid(path+"."+slot.rawValue,L10n.t("app.config.wheel.cells.singleLevel.error"))}
                try checkFits(inner,path+"."+slot.rawValue+".folder",places:places,levels:levels-1)
            }
        }
    }

    package static func object(_ cells:[WheelSlot:WheelCell]) -> [String:Any] {
        Dictionary(uniqueKeysWithValues:cells.map {slot,cell in (slot.rawValue,object(cell))})
    }
    package static func object(_ cell:WheelCell) -> [String:Any] {
        var fields:[String:Any]=["name":cell.name]
        if let image=cell.image {fields["image"]=image} else {fields["symbol"]=cell.symbol ?? WheelSymbols.fallback}
        switch cell.content {
        case .action(let action):fields["action"]=action.rawValue
        case .folder(let inner):fields["folder"]=object(inner)
        }
        return fields
    }
    /// TSK-WHEEL: up to eight places (the wheel's layout), each a symbol (TB-04) or an image (CFG-WHEEL), a name, and an action
    /// or, while levels remain, a folder of more.
    package static func wheelCells(_ value:JSON,_ path:String,places:[WheelSlot]=WheelSlot.layout(6),levels:Int=2) throws -> [WheelSlot:WheelCell] {
        var cells:[WheelSlot:WheelCell]=[:]
        for (name,value) in try object(value,path,keys:Set(places.map(\.rawValue))) {
            let at=path+"."+name,fields=try object(value,at,keys:["symbol","emoji","image","name","action","folder"])
            var symbol:String?,image:String?
            // TB-04: a symbol or a picture. An emoji (every file before TB-04) is read as the symbol nearest to it.
            switch (fields["symbol"],fields["image"],fields["emoji"]) {
            case (let s?,nil,nil):
                guard let text=s.text,WheelSymbols.names.contains(text) else {
                    throw Invalid(at+".symbol",L10n.t("app.config.wheel.cells.symbol.error",["value":s.text ?? ""]))
                }
                symbol=text
            case (nil,let i?,nil):image=try asset(i,at+".image",.image)
            case (nil,nil,let e?):
                guard let text=e.text else {throw Invalid(at+".emoji",L10n.t("app.config.wheel.cells.noIcon.error"))}
                symbol=WheelSymbols.symbol(forEmoji:text)
            case (nil,nil,nil):throw Invalid(at+".symbol",L10n.t("app.config.wheel.cells.noIcon.error"))
            default:throw Invalid(at,L10n.t("app.config.wheel.cells.icon.error"))
            }
            guard let label=fields["name"]?.text,(1...40).contains(label.count),label==label.trimmingCharacters(in:.whitespacesAndNewlines) else {
                throw Invalid(at+".name",L10n.t("app.config.wheel.cells.name.error"))
            }
            let content:WheelCell.Content
            switch (fields["action"],fields["folder"]) {
            case (let action?,nil):
                guard let id=action.text,let action=Action(rawValue:id),action != .none,action != .dictation else {throw Invalid(at+".action",L10n.t("app.config.wheel.cells.action.error"))}
                content = .action(action)
            case (nil,let folder?):
                guard levels>1 else {throw Invalid(at,levels == 1 && path.hasSuffix(".folder") ? L10n.t("app.config.wheel.cells.nestedFolder.error"):L10n.t("app.config.wheel.cells.noFolder.error"))}
                content = .folder(try wheelCells(folder,at+".folder",places:places,levels:levels-1))
            default:throw Invalid(at,L10n.t("app.config.wheel.cells.content.error"))
            }
            cells[WheelSlot(rawValue:name)!]=WheelCell(symbol:symbol,name:L10n.restored(label),content:content,image:image)
        }
        return cells
    }
    /// Every action in the wheel with its path, for the shared macro and held-key checks.
    package static func wheelActions(_ cells:[WheelSlot:WheelCell],_ path:String) -> [(String,Action)] {
        cells.flatMap {slot,cell -> [(String,Action)] in
            switch cell.content {
            case .action(let action):return [(path+"."+slot.rawValue+".action",action)]
            case .folder(let inner):return wheelActions(inner,path+"."+slot.rawValue+".folder")
            }
        }
    }
    /// The checks `overlayGuard` gives the main wheel, for every other wheel: macros must exist, and nothing held
    /// (the wheel only ever taps; it never sees a release to let a held key go).
    package static func checkWheelActions(_ cells:[WheelSlot:WheelCell],_ path:String,_ result:Configuration) throws {
        for (at,action) in wheelActions(cells,path).sorted(by:{$0.0<$1.0}) {
            switch action {
            case .user,.binding:
                guard result.macros[action.rawValue] != nil || result.sequences[action.rawValue] != nil else {throw Invalid(at,L10n.t("app.config.wheel.cells.macro.error"))}
            default:break
            }
            if result.macros[action.rawValue]?.mode == .hold {throw Invalid(at,L10n.t("app.config.wheel.cells.hold.error"))}
        }
    }

    /// Written by the `wheels` entry of `Configuration.blocks`. Global: every wheel's settings that differ (the main
    /// wheel's droplets are in `wheel`). An app's effective configuration (it has no `apps` of its own): only the
    /// droplets that differ from Global, place by place.
    package static func writeWheels(_ c:Configuration,_ reference:Configuration?) -> [String:Any] {
        var root:[String:Any]=[:]
        if c.apps.isEmpty,let reference {
            for (name,spec) in c.wheels.specs {
                let base=reference.wheels.cells(name)
                let changed=spec.cells.filter {base[$0.key] != $0.value}
                if !changed.isEmpty {root[name]=["cells":object(changed)]}
            }
            return root
        }
        for (name,spec) in c.wheels.specs {
            let ref=reference?.wheels.specs[name],d=Wheels.Spec()
            var f:[String:Any]=[:]
            func put<T:Equatable>(_ key:String,_ mine:T,_ theirs:T?,_ write:Any) {if reference == nil || mine != theirs {f[key]=write}}
            if let title=spec.title,reference == nil || title != ref?.title {f["title"]=title}
            put("open",spec.open,ref?.open ?? (name == Wheels.main ? .triggers:d.open),spec.open.rawValue)
            put("confirm",spec.confirm,ref?.confirm ?? d.confirm,spec.confirm.rawValue)
            put("confirmKey",spec.confirmKey,ref?.confirmKey ?? d.confirmKey,spec.confirmKey.rawValue)
            put("sticks",spec.sticks,ref?.sticks ?? d.sticks,spec.sticks.rawValue)
            put("slots",spec.slots,ref?.slots ?? d.slots,spec.slots)
            put("depth",spec.depth,ref?.depth ?? d.depth,spec.depth)
            let t=spec.timing,rt=ref?.timing ?? d.timing
            var timing:[String:Any]=[:]
            for (key,mine,theirs) in [("pickAt",t.pickAt,rt.pickAt),("noneUnder",t.noneUnder,rt.noneUnder),("folderAfter",t.folderAfter,rt.folderAfter),
                                      ("backAfter",t.backAfter,rt.backAfter),("clickTimeout",t.clickTimeout,rt.clickTimeout)] where reference == nil || mine != theirs {timing[key]=mine}
            if !timing.isEmpty {f["timing"]=timing}
            let l=spec.look,rl=ref?.look ?? d.look
            var look:[String:Any]=[:]
            if let color=l.color,reference == nil || l.color != rl.color {look["color"]=color}
            for (key,mine,theirs) in [("opacity",l.opacity,rl.opacity),("size",l.size,rl.size),("border",l.border,rl.border)] where reference == nil || mine != theirs {look[key]=mine}
            if reference == nil || l.labels != rl.labels {look["labels"]=l.labels.rawValue}
            if reference == nil || l.position != rl.position {look["position"]=l.position.rawValue}
            if !look.isEmpty {f["look"]=look}
            if name != Wheels.main,reference == nil || spec.cells != ref?.cells {f["cells"]=object(spec.cells)}
            if !f.isEmpty || ref == nil {root[name]=f}
        }
        return root
    }
}

extension Configuration.Block {
    /// CFG-WHEEL: the `wheels` entry of `Configuration.blocks`. Read by `overlayWheel` (it needs to know Global from an
    /// app and runs before the shared action checks), so this entry only writes, and keeps it on 恢复默认.
    package static let wheels = Configuration.Block(wheelsKey:"wheels")
    private init(wheelsKey:String) {
        key=wheelsKey
        parse={_,_ in}
        write={c,reference in Configuration.writeWheels(c,reference)}
        rows={[]}
    }
}
