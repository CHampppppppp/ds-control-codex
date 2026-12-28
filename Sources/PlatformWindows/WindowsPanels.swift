// The system's file panels, Explorer and the browser (XP-207).
import CWinShim
import DSBase
import Foundation
import WinSDK

public final class WindowsPanels: @unchecked Sendable {
    public enum Kind: Int32 { case open, openMany, folder, save }
    private let interface: WindowsInterface, engine: WindowsEngineLoop, owner: () -> HWND?

    /// `owner`: the window the panel belongs to; asked for on the interface thread.
    public init(interface: WindowsInterface, engine: WindowsEngineLoop, owner: @escaping () -> HWND?) {
        self.interface = interface; self.engine = engine; self.owner = owner
    }

    /// On the engine, which goes on with everything else until the user has chosen. Empty when they cancelled.
    /// `types`: patterns, "*.wav;*.mp3".
    public func show(_ kind: Kind, name: String? = nil, types: String? = nil, button: String? = nil) -> [URL] {
        var chosen: [URL]?
        interface.post { [engine, owner] in
            var count: UInt32 = 0
            let paths = ds5_panel(owner(), kind.rawValue, name.map(wide), types.map(wide), button.map(wide), &count)
            var urls: [URL] = [], at = paths
            for _ in 0..<count {
                guard let text = at else { break }
                let path = String(decodingCString: text, as: UTF16.self)
                urls.append(URL(fileURLWithPath: path))
                at = text + path.utf16.count + 1
            }
            ds5_panel_free(paths)
            engine.post { chosen = urls }
        }
        engine.runUntil { chosen != nil }
        return chosen ?? []
    }

    /// Shows the file in Explorer.
    @discardableResult public static func reveal(_ url: URL) -> Bool {
        let path = url.path.replacingOccurrences(of: "/", with: "\\")
        guard !path.contains("\""), FileManager.default.fileExists(atPath: url.path) else { return false }
        return start("explorer.exe", "/select,\"" + path + "\"")
    }
    /// A web page in the browser; a folder in Explorer; a file on this computer is only shown there, never started.
    @discardableResult public static func open(_ url: URL) -> Bool {
        if url.isFileURL {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else { return reveal(url) }
            // The backslash at the end: only ever the folder, not a program beside it with the same name.
            let path = url.path.replacingOccurrences(of: "/", with: "\\")
            return start(path.hasSuffix("\\") ? path : path + "\\", nil)
        }
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return false }
        return start(url.absoluteString, nil)
    }
    /// Settings, Privacy, Microphone.
    @discardableResult public static func openMicrophoneSettings() -> Bool { start("ms-settings:privacy-microphone", nil) }
    /// Settings, Bluetooth and devices.
    @discardableResult public static func openBluetoothSettings() -> Bool { start("ms-settings:bluetooth", nil) }
    static func start(_ what: String, _ arguments: String?) -> Bool {
        // Above 32 is success.
        Int(bitPattern: ShellExecuteW(nil, wide("open"), wide(what), arguments.map(wide), nil, SW_SHOWNORMAL)) > 32
    }
}
