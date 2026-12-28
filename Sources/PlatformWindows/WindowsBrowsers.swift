// The browsers our extension runs in (XP-306): which are here, which of them started a program, and where a place in a
// page is on the screen.
import CWinShim
import Foundation
import PAL
import WinSDK

public struct WindowsBrowser: Sendable {
    public let name: String, program: String
    /// Its settings in the registry.
    let key: String
    public static let all = [WindowsBrowser(name: "Chrome", program: "chrome.exe", key: #"Software\Google\Chrome"#),
                             WindowsBrowser(name: "Edge", program: "msedge.exe", key: #"Software\Microsoft\Edge"#)]

    /// Where it is installed; nil when it is not.
    public var path: String? {
        let key = #"Software\Microsoft\Windows\CurrentVersion\App Paths\"# + program
        return [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE].lazy.compactMap { Self.text($0, key) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }.first { FileManager.default.fileExists(atPath: $0) }
    }
    /// Opens a web page in it, or an empty one.
    @discardableResult public func open(_ address: String) -> Bool {
        guard let path, !address.contains("\""), let scheme = URL(string: address)?.scheme?.lowercased(),
              ["http", "https", "about"].contains(scheme) else { return false }
        return WindowsPanels.start(path, "\"" + address + "\"")
    }

    // MARK: The program the extension talks to

    /// Tells the browser where the native messaging host `host` is described.
    public func register(_ host: String, manifest: String) -> Bool {
        let place = key + #"\NativeMessagingHosts\"# + host, text = wide(manifest)
        if Self.text(HKEY_CURRENT_USER, place) == manifest { return true }
        return RegSetKeyValueW(HKEY_CURRENT_USER, wide(place), nil, DWORD(REG_SZ), text, DWORD(text.count * 2)) == ERROR_SUCCESS
    }
    public func registered(_ host: String) -> String? { Self.text(HKEY_CURRENT_USER, key + #"\NativeMessagingHosts\"# + host) }

    private static func text(_ root: HKEY?, _ key: String) -> String? {
        var size: DWORD = 0
        guard RegGetValueW(root, wide(key), nil, DWORD(RRF_RT_REG_SZ), nil, nil, &size) == ERROR_SUCCESS, size > 1 else { return nil }
        var units = [UInt16](repeating: 0, count: Int(size) / 2 + 1)
        guard RegGetValueW(root, wide(key), nil, DWORD(RRF_RT_REG_SZ), nil, &units, &size) == ERROR_SUCCESS else { return nil }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    // MARK: Running

    /// The browser that started `process`, itself or through others: the process its windows belong to.
    public static func owner(of process: Int32) -> Int32? { look(process)?.process }
    /// Which browser it is, or belongs to.
    public static func of(_ process: Int32) -> WindowsBrowser? { look(process)?.browser }
    private static func look(_ process: Int32) -> (process: Int32, browser: WindowsBrowser)? {
        guard let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0), snapshot != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(snapshot) }
        var known: [DWORD: (parent: DWORD, browser: WindowsBrowser?)] = [:]
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        guard Process32FirstW(snapshot, &entry) else { return nil }
        repeat {
            let name = withUnsafeBytes(of: entry.szExeFile) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }.lowercased()
            known[entry.th32ProcessID] = (entry.th32ParentProcessID, all.first { $0.program == name })
        } while Process32NextW(snapshot, &entry)
        var at = DWORD(bitPattern: process), found: (Int32, WindowsBrowser)?
        for _ in 0..<8 {
            guard let here = known[at] else { break }
            // The outermost of a run of them: its own helpers have the same name.
            if let browser = here.browser { found = (Int32(bitPattern: at), browser) } else if found != nil { break }
            at = here.parent
        }
        return found
    }

    /// Where `point` of the page in front is on the screen. `size`: the page's, in the units of `point`; so neither the
    /// screen's scale nor the page's zoom matters. nil when no page of about that shape is in front.
    public static func screenPoint(_ point: CGPoint, of size: CGSize) -> CGPoint? {
        final class Found { var pages: [RECT] = [] }
        let found = Found()
        guard size.width > 0, size.height > 0, let front = GetForegroundWindow() else { return nil }
        EnumChildWindows(front, { window, context in
            var name = [UInt16](repeating: 0, count: 64), rect = RECT()
            let count = GetClassNameW(window, &name, 64)
            if IsWindowVisible(window), String(decoding: name.prefix(Int(count)), as: UTF16.self) == "Chrome_RenderWidgetHostHWND", GetWindowRect(window, &rect),
               rect.right > rect.left, rect.bottom > rect.top {
                Unmanaged<Found>.fromOpaque(UnsafeRawPointer(bitPattern: Int(context))!).takeUnretainedValue().pages.append(rect)
            }
            return true
        }, LPARAM(Int(bitPattern: Unmanaged.passUnretained(found).toOpaque())))
        /// How much wider than high it is compared with the page: 1 when it is the page.
        func shape(_ rect: RECT) -> Double { abs(log(Double(rect.right - rect.left) / Double(rect.bottom - rect.top) * size.height / size.width)) }
        guard let page = found.pages.min(by: { shape($0) < shape($1) }), shape(page) < 0.02 else { return nil }
        let scale = Double(page.right - page.left) / size.width
        return CGPoint(x: Double(page.left) + point.x * scale, y: Double(page.top) + point.y * scale)
    }
}
