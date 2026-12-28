import DSBase
import Foundation

/// AC-COVER B10: what the user confirmed on the controller, kept by the App alone, away from `local.json`.
///
/// `local.json` can be edited by anyone who can write the user's files (an Agent too). A value there that needs the
/// controller's confirmation (录完自动整理 on, and with which Agent) only takes effect while it is the one confirmed
/// here; turning it off needs no confirmation and clears it here at once. Nothing in `dsctl`, the tool service or the
/// page writes this file: only a redeemed confirmation (`MemoTidy`) and turning off.
package final class ConfirmedValues {
    package static let shipped = URL(fileURLWithPath: AppFolders.data() + "/confirmed.json")
    package static let shared = ConfirmedValues(file: shipped)

    package let file: URL
    private var values: [String: String] = [:]
    package var log: (String) -> Void = { _ in }

    package init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file), let read = try? JSONSerialization.jsonObject(with: data) as? [String: String] { values = read }
    }

    package func value(_ key: String) -> String? { values[key] }
    /// Sets one value (nil removes it) and writes the file, readable by this user only.
    package func set(_ key: String, _ value: String?) {
        guard values[key] != value else { return }
        values[key] = value
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])
            try Files.writePrivate(data, to: file.path)
        } catch { log("⚠️ confirmed.json 写入失败：\(error)") }
    }
}
