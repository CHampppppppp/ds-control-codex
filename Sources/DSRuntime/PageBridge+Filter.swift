import DSConfig
import Foundation

/// FILTER: the page's 工坊 › 滤镜 writes the chain being drawn (`config.json` `filter.current`,
/// `Configuration+Filter.swift`). `chain` is a list of steps as the file writes them; it goes through the file's own
/// checks, so the page cannot store what `dsctl` or the file would refuse. Like `useTheme` it goes through
/// `writeSettings` (history, 撤销), and the page hears the new chain in the next status (`Snapshot.filter`), where the
/// one `activate` cue plays: a switch from here, `dsctl filter` or 撤销 looks and sounds the same.
extension PageBridge {
    package static let filterCommands: [String: Command] = [
        "setFilter": .init(["chain"]) { request in
            let chain: [FilterStep]
            do { chain = try FilterStep.chain(object: request.payload["chain"] as Any) }
            catch { request.fail("INVALID_MESSAGE", (error as? Configuration.Invalid)?.description ?? L10n.t("app.appBridge.payload.error")); return }
            request.bridge.writeSettings(request, { $0.filter.current = chain }) { ["chain": chain.map(\.object)] }
        },
    ]
}
