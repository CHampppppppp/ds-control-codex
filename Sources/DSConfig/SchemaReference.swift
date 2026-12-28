import Foundation

/// AC-CLI: `docs/config-reference.md`, rendered from `Schema.data`. `ConfigReferenceTests` fails when the file differs;
/// regenerate with `DS_WRITE_CONFIG_REFERENCE=1 swift test --filter ConfigReferenceTests`.
package enum SchemaReference {
    package static var markdown: String {
        let d = Schema.data
        var out: [String] = []
        func cell(_ value: Any?) -> String {
            switch value {
            case nil, is NSNull: return ""
            case let s as String: return s.replacingOccurrences(of: "|", with: "\\|")
            case let list as [Any]: return list.map { cell($0) }.joined(separator: ", ")
            default: return CanonicalJSON.encode(value).replacingOccurrences(of: "|", with: "\\|")
            }
        }
        func table(_ header: [String], _ rows: [[String]]) {
            out.append("| " + header.joined(separator: " | ") + " |")
            out.append("|" + header.map { _ in " --- |" }.joined())
            for row in rows { out.append("| " + row.joined(separator: " | ") + " |") }
            out.append("")
        }
        func section(_ title: String) { out.append("## " + title); out.append("") }

        out += ["# DS Control configuration reference", "",
                "Generated from the validator's own tables (`Sources/DSConfig/Schema.swift`). Do not edit by hand:",
                "`DS_WRITE_CONFIG_REFERENCE=1 swift test --filter ConfigReferenceTests` rewrites it. `dsctl schema` gives the same data as JSON.", "",
                "Change the configuration only through `dsctl plan` / `dsctl commit` (or the settings page); a file written by hand that does not pass is not loaded.", ""]

        section("Top-level keys")
        out.append("Configuration: " + cell(d["rootKeys"]).split(separator: ",").map { "`\($0.trimmingCharacters(in: .whitespaces))`" }.joined(separator: ", "))
        out.append("")
        out.append("Kept on this Mac only (never shared, never written by a tool): " + (d["localKeys"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: ", "))
        out.append("")
        out.append("Recorded by DS Control when it saves the file (read and ignored; not part of the version): " + (d["recordKeys"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: ", "))
        out.append("")

        section("Naming an object (refs)")
        table(["Ref", "Names"], (d["refs"] as? [[String: String]] ?? []).map { ["`\($0["form"]!)`", cell($0["names"])] })

        section("Operations")
        table(["op", "Fields", "Example"], (d["ops"] as? [[String: Any]] ?? []).map { ["`\(cell($0["op"]))`", cell($0["fields"]), "`\(cell($0["example"]))`"] })
        out.append("`add` collections: " + (d["addCollections"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: ", "))
        out.append("")

        section("Blocks only a person may change")
        out.append("Any write that touches these is refused with `HUMAN_ONLY`; ask the user to change it in the settings page: " + (d["humanOnlyBlocks"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: ", "))
        out.append("")

        section("Rules")
        out.append("Safety rules (a plan that breaks one is refused): " + (d["safetyRules"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: ", "))
        out.append("")
        let warnings = d["warningRules"] as? [String] ?? []
        out.append("Warning rules (reported, not refused): " + (warnings.isEmpty ? "none yet" : warnings.map { "`\($0)`" }.joined(separator: ", ")))
        out.append("")

        section("Blocks and their settings")
        for block in d["blocks"] as? [[String: Any]] ?? [] {
            let key = block["key"] as? String ?? ""
            out.append("### `\(key)`" + (block["humanOnly"] as? Bool == true ? " (person only)" : ""))
            out.append("")
            let rows = block["settings"] as? [[String: Any]] ?? []
            if rows.isEmpty { out.append(block["planned"] as? Bool == true ? "Not in the configuration yet." : "No setting rows."); out.append(""); continue }
            table(["Path", "Label", "Kind", "Min", "Max", "Options"], rows.map {
                ["`\(cell($0["path"]))`", cell($0["label"]), cell($0["kind"]), cell($0["min"]), cell($0["max"]), cell($0["options"])]
            })
        }

        section("Parameters")
        table(["Path", "Label", "Kind", "Min", "Max", "Options"], (d["parameters"] as? [[String: Any]] ?? []).map {
            ["`parameters.\(cell($0["path"]))`", cell($0["label"]), cell($0["kind"]), cell($0["min"]), cell($0["max"]), cell($0["options"])]
        })

        section("Actions")
        table(["Id", "Label"], (d["actions"] as? [[String: Any]] ?? []).map { ["`\(cell($0["id"]))`", cell($0["label"])] })

        for (title, key) in [("Base slots", "baseSlots"), ("Macro slots (L1 layer)", "macroSlots")] {
            section(title)
            table(["Slot", "Label", "Allowed actions"], (d[key] as? [[String: Any]] ?? []).map {
                ["`\(cell($0["id"]))`", cell($0["label"]), cell($0["allowedActions"])]
            })
        }

        section("System gestures")
        table(["Entry"], (d["systemGestures"] as? [[String: Any]] ?? []).map { ["`\(CanonicalJSON.encode($0))`"] })
        return out.joined(separator: "\n")
    }
}
