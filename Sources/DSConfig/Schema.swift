import Foundation

/// AC-CLI: `schema` — the structure the validator accepts, read from the validator's own tables (card rule 6): the
/// top-level keys, each block's setting rows, the parameters' ranges, the actions, the slots and what each allows,
/// how to name an object, the five operations, the collections `add` takes, the safety and warning rules, and the
/// blocks only a person may change. `docs/config-reference.md` is this same data as Markdown (`SchemaReference`).
package enum Schema {
    /// How to name an object (the grammar of `ConfigRef`).
    static let refs: [[String: String]] = [
        ["form": "global", "names": "the whole configuration (Global and its blocks)"],
        ["form": "profile:default", "names": "Global's bindings"],
        ["form": "profile:<bundle id>", "names": "an app's Profile"],
        ["form": "profile:<p>/slot:<slot>", "names": "a button slot of the base layer"],
        ["form": "profile:<p>/macro-slot:<slot>", "names": "a button slot of the L1 macro layer"],
        ["form": "macro:<id>", "names": "a macro (cmd_grave, user:<name> ...)"],
        ["form": "combo:<p>/<trigger>", "names": "a combo (seq: / hold: / double: / chord: / tap:)"],
        ["form": "wheel:<name>", "names": "a wheel's settings"],
        ["form": "wheel:<name>/item:<slot>", "names": "a wheel's droplet"],
        ["form": "gesture:<trigger>", "names": "a system gesture (input.gestures)"],
        ["form": "block:<name>", "names": "a top-level block"],
        ["form": "setting:<path>", "names": "any field by its path (light.brightness, or light/apps/com.x when a name has dots)"],
        ["form": "asset:<path>", "names": "a file in assets/ (read only)"],
    ]
    package static var refForms: [String] { refs.map { $0["form"]! } }
    /// What a binding's value may be: an action name, or one of these forms (`ToolSugar` turns them into operations).
    package static let actionForms: [[String: String]] = [
        ["form": "<action id>", "means": "one of `actions` (or a user macro, user:<name>)", "example": #""zoomIn""#],
        ["form": #"{"keys":"cmd+["}"#, "means": "press a shortcut: key names (see keyCodes) joined by +, or a list of key codes; makes a binding:<n> macro", "example": #"{"keys":"cmd+shift+]"}"#],
        ["form": #"{"text":"..."}"#, "means": "type the text", "example": #"{"text":"hello"}"#],
        ["form": #"{"open":"..."}"#, "means": "open an app (bundle id) or a path", "example": #"{"open":"com.apple.Safari"}"#],
    ]
    /// What an app's Profile holds: only what differs from Global, in these parts.
    static var profile: [String: Any] {
        ["ref": "profile:<bundle id>",
         "create": #"{"op":"add","collection":"profile","id":"<bundle id>","value":{}}"#,
         "findBundleId": "dsctl apps <name>",
         "inherits": "everything not set in the Profile comes from Global (profile:default)",
         "parts": [
            ["key": "base", "holds": "slot → action, the base layer", "ref": "profile:<p>/slot:<slot>", "slots": "baseSlots"],
            ["key": "macro", "holds": "slot → action, the L1 layer", "ref": "profile:<p>/macro-slot:<slot>", "slots": "macroSlots"],
            ["key": "triggers", "holds": "trigger → action, the combos", "ref": "combo:<p>/<trigger>",
             "add": #"{"op":"add","collection":"combo:<p>","id":"double:square","value":"selectAll"}"#],
            ["key": "returnGuard", "holds": "the Return guard's actions for this app", "ref": "setting:apps/<p>/returnGuard"],
            ["key": "parameters", "holds": "parameters for this app (see parameters)", "ref": "setting:apps/<p>/parameters/<name>"],
            ["key": "wheels", "holds": "wheel settings for this app", "ref": "setting:apps/<p>/wheels"],
            ["key": "enabled", "holds": "false turns the Profile off without deleting it: Global applies in this app (absent: on; not for DS Control's own Profile)", "ref": "setting:apps/<p>/enabled"],
            ["key": "theme", "holds": "the theme put on while this Profile is in effect (a theme id; absent: keep the chosen one)", "ref": "setting:apps/<p>/theme"],
         ] as [[String: String]],
         "triggers": triggers["forms"]!, "inputs": triggers["inputs"]!]
    }
    /// How a combo or a system gesture is written (also `catalog triggers`).
    package static var triggers: [String: Any] {
        ["forms": ["tap:<input>", "hold:<input>", "double:<input>", "chord:<a>+<b>", "seq:<held>><step>,<step>", "hold:<a>+<b>@<seconds>"],
         "examples": ["double:square", "hold:options", "chord:l1+r1", "seq:l1>up,down", "hold:l3+r3@1.0"],
         "inputs": Bindings.buttons + Bindings.sticks + Bindings.fulls + Bindings.edges + Array(Bindings.touch.keys).sorted()]
    }
    /// The five operations and their fields.
    static let ops: [[String: Any]] = [
        ["op": "set", "fields": ["ref", "field?", "value"], "example": #"{"op":"set","ref":"setting:light.brightness","value":0.4}"#],
        ["op": "unset", "fields": ["ref", "field?"], "example": #"{"op":"unset","ref":"profile:default/slot:cross"}"#],
        ["op": "add", "fields": ["collection", "id", "value"], "example": #"{"op":"add","collection":"macro","id":"user:copy","value":{"keyCodes":[55,8]}}"#],
        ["op": "remove", "fields": ["ref"], "example": #"{"op":"remove","ref":"macro:user:copy"}"#],
        ["op": "rename", "fields": ["ref", "newId"], "example": #"{"op":"rename","ref":"macro:user:copy","newId":"user:copy2"}"#],
    ]

    /// Everything, by section.
    package static var data: [String: Any] {
        let catalog = Configuration.catalog
        let actionIDs = (catalog["actions"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        let blockKeys = Set(Configuration.blocks.map(\.key))
        let blocks: [[String: Any]] = Configuration.blocks.map(\.key).sorted().map { key in
            ["key": key, "humanOnly": ToolHumanOnly.blocks.contains(key),
             "settings": Configuration.blocks.first { $0.key == key }!.settings]
        } + ToolHumanOnly.blocks.subtracting(blockKeys).sorted().map { ["key": $0, "humanOnly": true, "settings": [[String: Any]](), "planned": true] }
        return [
            "schemaVersion": 1,
            "rootKeys": Configuration.rootKeys.subtracting(Configuration.localKeys).subtracting(Configuration.recordKeys).sorted(),
            "localKeys": Configuration.localKeys.sorted(),
            "recordKeys": Configuration.recordKeys.sorted(),
            "blocks": blocks,
            "parameters": catalog["parameters"] ?? [],
            "actions": catalog["actions"] ?? [],
            "systemGestures": catalog["systemGestures"] ?? [],
            "readOnlyGestures": catalog["readOnlyGestures"] ?? [],
            "baseSlots": compactSlots(catalog["baseSlots"], all: actionIDs) ?? [],
            "macroSlots": compactSlots(catalog["macroSlots"], all: actionIDs) ?? [],
            "actionForms": actionForms,
            "profile": profile,
            "holdUnsupportedSlots": catalog["holdUnsupportedSlots"] ?? [:],
            "refs": refs,
            "ops": ops,
            "addCollections": ConfigOp.collections,
            "safetyRules": SafetyRules.all.map(\.name),
            "warningRules": WarningRules.all.map(\.name),
            "humanOnlyBlocks": ToolHumanOnly.blocks.sorted(),
        ]
    }

    /// `schema [<root>]`: everything, one section, or one block (`schema light`).
    package static func reply(root: String?) throws -> [String: Any] {
        let all = data
        guard var root else { return ["ok": true, "schema": all, "sections": all.keys.sorted()] }
        if root == "apps" { root = "profile" }
        if let section = all[root] { return ["ok": true, "root": root, "schema": section] }
        if let block = (all["blocks"] as? [[String: Any]])?.first(where: { $0["key"] as? String == root }) {
            return ["ok": true, "root": root, "schema": block]
        }
        let available = all.keys.sorted() + ((all["blocks"] as? [[String: Any]]) ?? []).compactMap { $0["key"] as? String }
        throw ConfigProblem(.unknownRef, rule: "schema.root", ref: root, available: available)
    }

    /// Slots with a long `allowedActions` written as what they leave out of `all` (`allowedActionsExcept`).
    package static func compactSlots(_ slots: Any?, all: [String]) -> Any? {
            guard let slots = slots as? [[String: Any]] else { return slots }
            return slots.map { slot -> [String: Any] in
                guard let allowed = slot["allowedActions"] as? [String] else { return slot }
                let missing = all.filter { !allowed.contains($0) }, extra = allowed.filter { !all.contains($0) }
                guard missing.count < allowed.count else { return slot }
                var slot = slot
                slot["allowedActions"] = nil
                slot["allowedActionsExcept"] = missing
                if !extra.isEmpty { slot["allowedActionsAlso"] = extra }
                return slot
            }
    }
}
