import DSConfig
import Foundation

// AC-CORE: the same reading of the table with the App's own `Names.Table` (a test may build its own table); the library's
// versions read `ConfigNames.shipped`, which a golden test keeps equal to `Names.table`.
extension Configuration.Light {
    package func order(_ table: Names.Table) -> [String] { priority ?? table.lightPriority }
    package func look(_ name: String, in table: Names.Table, app: String? = nil, theme: LightRGB? = nil) -> LightLook {
        var source = name
        if let kind = AgentKind.allCases.first(where: { $0.event == name }) { source = agentState(kind) }
        var look = states[source] ?? table.lightStates[source]?.look ?? .init()
        if name == "normal", let app, let color = apps[app] { look.color = color }
        if name == "normal", followTheme, let theme { look.color = theme }   // TASTE-605
        return look
    }
}
