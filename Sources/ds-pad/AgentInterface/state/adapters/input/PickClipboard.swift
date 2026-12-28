// PICK-KEYS adapter: the system clipboard for `dsctl pick clipboard`. Text only. What a password manager marked as a
// secret (nspasteboard.org's concealed type) is never given to the Agent; a picture or another kind is named, not read.
import AppKit
import DSConfig
import Foundation

enum PickClipboard {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func read(_ board: NSPasteboard = .general) -> CLIPickClipboard {
        let types = board.types ?? []
        if types.contains(concealed) { return CLIPickClipboard(text: nil, concealed: true) }
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
        if let text = board.string(forType: .string), !text.isEmpty {
            let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            return CLIPickClipboard(text: String(clean.prefix(PickRegistry.maxClipboardChars)), chars: clean.count, files: files)
        }
        var kinds: [String] = []
        if types.contains(.tiff) || types.contains(.png) { kinds.append("image") }
        if kinds.isEmpty, files.isEmpty, !types.isEmpty { kinds.append("other") }
        return CLIPickClipboard(text: nil, files: files, kinds: kinds)
    }

    /// Puts `text` on the clipboard in place of what was there; false when the clipboard did not take it.
    static func write(_ text: String, to board: NSPasteboard = .general) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }
}
