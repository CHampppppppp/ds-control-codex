import Foundation

/// The page's catalog: slot labels, the actions each slot allows (asked of the validator itself), parameters and
/// the blocks' setting rows. Each domain supplies its own labels and rows.
extension Configuration {
    /// The base layer's slots, as the page lists them (AC-COVER B2: and the key facts' plain presses).
    package static let baseSlotIDs=["cross","circle","square","triangle","create","options","optionsHold","l1","r1","l2","r2","l3","r3","home","touchpad","touchpadHold","up","down","left","right"]
    /// Uses the validator itself to derive slot timing restrictions, avoiding a second ruleset.
    /// Built once: it asks the validator about every action in every slot (hundreds of validations), and nothing
    /// it depends on changes while the App runs.
    @PerLanguage package static var catalog:[String:Any] = {
        let labels=["cross":L10n.t("app.config.catalog.cross.name"),"circle":L10n.t("app.config.catalog.circle.name"),"square":L10n.t("app.config.catalog.square.name"),"triangle":L10n.t("app.config.catalog.triangle.name"),"create":"Create","options":L10n.t("app.config.catalog.options.name"),"optionsHold":L10n.t("app.config.catalog.optionsHold.name"),
                    "l2":"L2","r2":"R2","r3":L10n.t("app.config.catalog.r3.name"),"home":"PS","touchpad":L10n.t("app.config.catalog.touchpad.name"),"touchpadHold":L10n.t("app.config.catalog.touchpadHold.name"),
                    "up":L10n.t("app.config.catalog.up.name"),"down":L10n.t("app.config.catalog.down.name"),"left":L10n.t("app.config.catalog.left.name"),"right":L10n.t("app.config.catalog.right.name"),"rightStickUp":L10n.t("app.config.catalog.rightStickUp.name"),"rightStickDown":L10n.t("app.config.catalog.rightStickDown.name"),
                    "none":L10n.t("app.config.catalog.none.name"),"mouse_left":L10n.t("app.config.catalog.mouse_left.name"),"mouse_right":L10n.t("app.config.catalog.mouse_right.name"),"mouse_middle":L10n.t("app.config.catalog.mouse_middle.name"),"return":L10n.t("app.config.catalog.return.name"),"shift_return":L10n.t("app.config.catalog.shift_return.name"),"backspace":L10n.t("app.config.catalog.backspace.name"),"cmd_grave":L10n.t("app.config.catalog.cmd_grave.name"),"cmd_tab":L10n.t("app.config.catalog.cmd_tab.name"),"tab":"Tab","shift_tab":"Shift+Tab","escape":"Escape","space":L10n.t("app.config.catalog.space.name"),
                    "arrow_up":L10n.t("app.config.catalog.arrow_up.name"),"arrow_down":L10n.t("app.config.catalog.arrow_down.name"),"arrow_left":L10n.t("app.config.catalog.arrow_left.name"),"arrow_right":L10n.t("app.config.catalog.arrow_right.name"),"paste":L10n.t("app.config.catalog.paste.name"),"copy":L10n.t("app.config.catalog.copy.name"),"cut":L10n.t("app.config.catalog.cut.name"),"undo":L10n.t("app.config.catalog.undo.name"),"selectAll":L10n.t("app.config.catalog.selectAll.name"),"redo":L10n.t("app.config.catalog.redo.name"),"save":L10n.t("app.config.catalog.save.name"),"interrupt":L10n.t("app.config.catalog.interrupt.name"),"zoomIn":L10n.t("app.config.catalog.zoomIn.name"),"zoomOut":L10n.t("app.config.catalog.zoomOut.name"),"reset":L10n.t("app.config.catalog.reset.name"),"slash":L10n.t("app.config.catalog.slash.name"),"at":L10n.t("app.config.catalog.at.name"),"dictation":L10n.t("app.config.catalog.dictation.name"),"dictation_toggle":L10n.t("app.config.catalog.dictation_toggle.name"),"handoff":L10n.t("app.config.catalog.handoff.name"),"memo_record":L10n.t("app.config.catalog.memo_record.name"),"keyboard_toggle":L10n.t("app.config.catalog.keyboard_toggle.name"),"aida_toggle":L10n.t("app.config.catalog.aida_toggle.name"),"computers":L10n.t("app.config.catalog.computers.name"),
                    "media_play":L10n.t("app.config.catalog.media_play.name"),"media_next":L10n.t("app.config.catalog.media_next.name"),"media_prev":L10n.t("app.config.catalog.media_prev.name"),"volume_up":L10n.t("app.config.catalog.volume_up.name"),"volume_down":L10n.t("app.config.catalog.volume_down.name"),"volume_mute":L10n.t("app.config.catalog.volume_mute.name"),
                    "screenshot_full":L10n.t("app.config.catalog.screenshot_full.name"),"screenshot_area":L10n.t("app.config.catalog.screenshot_area.name"),
                    "leftStick":L10n.t("app.config.catalog.leftStick.name"),"rightStick":L10n.t("app.config.catalog.rightStick.name"),
                    "pad_up":L10n.t("app.config.catalog.pad_up.name"),"pad_down":L10n.t("app.config.catalog.pad_down.name"),"pad_left":L10n.t("app.config.catalog.pad_left.name"),"pad_right":L10n.t("app.config.catalog.pad_right.name"),"pad_confirm":L10n.t("app.config.catalog.pad_confirm.name"),"pad_back":L10n.t("app.config.catalog.pad_back.name"),
                    "pad_primary":L10n.t("app.config.catalog.pad_primary.name"),"pad_options":L10n.t("app.config.catalog.pad_options.name"),"pad_prevTab":L10n.t("app.config.catalog.pad_prevTab.name"),"pad_nextTab":L10n.t("app.config.catalog.pad_nextTab.name"),
                    "pad_prevSection":L10n.t("app.config.catalog.pad_prevSection.name"),"pad_nextSection":L10n.t("app.config.catalog.pad_nextSection.name"),"pad_home":L10n.t("app.config.catalog.pad_home.name"),
                    "pad_move":L10n.t("app.config.catalog.pad_move.name"),"pad_scroll":L10n.t("app.config.catalog.pad_scroll.name")].merging(parameterLabels) {$1}.merging(Input.actionLabels) {$1}
        /// `own`: the slot as DS Control's Profile sees it (`apps[selfApp]`), where the interface keys are allowed.
        func slots(_ group:String,_ ids:[String],own:Bool=false) -> [[String:Any]] {
            let allowed=allowedSlots(group,ids,own:own)
            return ids.map { id in
                ["id":id,"label":labels[id] ?? id.uppercased(),"allowedActions":Action.allCases.map(\.rawValue).filter {allowed[$0]!.contains(id)}]
            }
        }
        var parameters:[[String:Any]]=bounds.keys.sorted().map {
            var entry:[String:Any]=["path":$0,"label":labels[$0] ?? $0,"kind":"number","min":bounds[$0]!.lowerBound,"max":bounds[$0]!.upperBound]
            if let choices=choices[$0] {entry["options"]=choices}
            return entry
        }
        parameters+=Parameters().switches.keys.sorted().map {["path":$0,"label":labels[$0] ?? $0,"kind":"boolean","min":NSNull(),"max":NSNull()]}
        let baseIDs=baseSlotIDs
        let ownDefaults=(try? JSONSerialization.jsonObject(with:Data(selfDefaultsJSON.utf8))) ?? [:]
        return ["baseSlots":slots("base",baseIDs),
                "macroSlots":slots("macro",["cross","circle","square","triangle","create","options","l3","up","down","left","right","r1","r2","r3","rightStickUp","rightStickDown"]),
                // Interface keys are listed with the rest; each slot's allowedActions says where they may go.
                // CFG-INPUT: system actions only go in `input.gestures`; `systemGestures` lists them with their labels.
                "actions":Action.allCases.filter {!$0.system}.map {["id":$0.rawValue,"label":labels[$0.rawValue] ?? $0.rawValue]},
                // TSK-PAD-NATIVE step 2: DS Control's own Profile. The page shows `defaults` under the user's changes and
                // saves only the slots that differ from it, as `object(relativeTo: appStart)` writes them.
                "selfProfile":["id":selfApp,"defaults":ownDefaults,"baseSlots":slots("base",baseIDs+["leftStick","rightStick"],own:true)],
                "returnGuardActions":Action.allCases.filter {builtIn.keyPlan($0) != nil}.map(\.rawValue),
                "macroIDs":["dictation","dictation_toggle","cmd_grave"]+KeyTable.Shortcut.allCases.map(\.rawValue),
                "keyCodes":keycodes.sorted().map {["code":$0,"label":String($0)] as [String:Any]},
                "holdUnsupportedSlots":["base":baseHoldUnsupported.sorted(),"macro":macroHoldUnsupported.sorted()],
                "parameters":parameters,
                // CFG-CORE: every block's rows (path, label, kind, range or options), for the settings page.
                "settings":blocks.flatMap(\.settings)+typedTexts,
                // CFG-INPUT: the system gestures moved to `input.gestures` (the 系统手势 settings section); these two stay fixed.
                "readOnlyGestures":Input.readOnlyGestures,
                // FACTORY: the shortcuts every install has (trigger → action), marked 出厂默认 on the 键位 page.
                "factoryShortcuts":Dictionary(uniqueKeysWithValues:factoryShortcuts.map {($0.key.key,$0.value.rawValue)}),
                "systemGestures":Input.systemCatalog]
    }()
    /// SETTINGS-REACH: what `slash` and `at` type. They are top-level texts, not a block's fields, and are read the same way
    /// (`Configuration.overlay`): 1–4 ASCII characters.
    private static var typedTexts:[[String:Any]] {
        [("slashText","setup.block.slashText.name"),("atText","setup.block.atText.name")].map {
            ["path":$0.0,"label":L10n.t($0.1),"kind":"text","pattern":"^[ -~]{1,4}$"]
        }
    }
    /// Which of the slots each action may go in. One validation has the action in all of them; only a refused one is
    /// split, so the usual action costs one instead of one for each slot (5 s of it on Windows, where the engine waited).
    package static func allowedSlots(_ group:String,_ ids:[String],own:Bool) -> [String:Set<String>] {
        func accepted(_ action:Action,_ ids:ArraySlice<String>) -> [String] {
            let layer:[String:Any]=[group:Dictionary(uniqueKeysWithValues:ids.map {($0,action.rawValue)})]
            let input:[String:Any] = own ? ["schemaVersion":1,"apps":[selfApp:layer]]:layer.merging(["schemaVersion":1]) {a,_ in a}
            if let data=try? JSONSerialization.data(withJSONObject:input),(try? validated(data)) != nil {return Array(ids)}
            guard ids.count>1 else {return []}
            let middle=ids.startIndex+ids.count/2
            return accepted(action,ids[..<middle])+accepted(action,ids[middle...])
        }
        // None depends on another: over the cores, as the page waits for this.
        let actions=Action.allCases,lock=NSLock()
        var allowed:[String:Set<String>]=[:]
        DispatchQueue.concurrentPerform(iterations:actions.count) { index in
            let slots=Set(accepted(actions[index],ids[...]))
            lock.lock();allowed[actions[index].rawValue]=slots;lock.unlock()
        }
        return allowed
    }
    package var catalogIncludingMacros:[String:Any] {
        var result=Self.catalog
        // XP-104 (2026-12-22): the plans this system has nothing for, which the page asks to choose again here.
        result["keysElsewhere"]=macros.filter {$0.value.keys() == nil}.keys.sorted()
        let ids=(Array(macros.keys)+Array(sequences.keys)).filter {$0.hasPrefix("user:")}.sorted()
        guard !ids.isEmpty else {return result}
        result["returnGuardActions"]=(result["returnGuardActions"] as! [String])+ids
        result["macroIDs"]=(result["macroIDs"] as! [String])+ids
        result["actions"]=(result["actions"] as! [[String:String]])+ids.map {["id":$0,"label":String($0.dropFirst(5))]}
        func adding(_ slots:[[String:Any]]) -> [[String:Any]] {
            slots.map {slot in
                guard slot["id"] as? String != "leftStick",slot["id"] as? String != "rightStick" else {return slot}
                var slot=slot;slot["allowedActions"]=(slot["allowedActions"] as! [String])+ids;return slot
            }
        }
        for field in ["baseSlots","macroSlots"] {result[field]=adding(result[field] as! [[String:Any]])}
        var own=result["selfProfile"] as! [String:Any]
        own["baseSlots"]=adding(own["baseSlots"] as! [[String:Any]])
        result["selfProfile"]=own
        return result
    }
}
