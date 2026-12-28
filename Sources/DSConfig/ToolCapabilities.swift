import Foundation

/// AC-COVER B1 (supplement §四 1): what this build's Agent tool can do, one word each: the wire version `dsctl` and
/// the App speak (`wire:2`) and every command (`cmd:bind`, `cmd:macro-add`, `cmd:status` for `dsctl` alone).
/// `dsctl --capabilities` prints the list; `scripts/check-tool-capabilities.sh` adds `tool:dsctl` and `tool:agent-skill`,
/// refuses a package that would take away what the installed one has (so a newer build never quietly removes the
/// Agents' tool), and `package-app.sh` writes the list into Info.plist (`DSControlToolCapabilities`).
package enum ToolCapabilities {
    package static var list: [String] {
        ["wire:\(ToolWire.version)"] + CLICommands.all.map { "cmd:" + ($0.name.isEmpty ? "status" : $0.name.replacingOccurrences(of: " ", with: "-")) }
    }
}
