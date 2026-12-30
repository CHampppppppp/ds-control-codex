// The Windows half of PAL's Tray (XP-201): an icon in the notification area and its menu.
import Foundation
import PAL
import WinSDK

public final class WindowsTray: Tray, @unchecked Sendable {
    /// Keep Explorer's notification identity stable when changing the tray artwork.
    static let iconID: UINT = 1
    private static let message = UINT(WM_APP) + 2

    public var onAction: ((String) -> Void)?
    public var onOpen: (() -> Void)?

    private let interface: WindowsInterface, engine: any EngineLoop
    // The interface thread's.
    private var content: TrayContent?
    private var added = false
    /// The items of the menu opened last: a choice belongs to what the person saw, not to what came since.
    private var offered: [TrayItem] = []
    private let taskbarCreated = RegisterWindowMessageW(wide("TaskbarCreated"))

    /// On the interface thread.
    public init(interface: WindowsInterface, engine: any EngineLoop) {
        self.interface = interface; self.engine = engine
        interface.parts.append { [weak self] in self?.handle($0, $1, $2) }
    }

    public func show(_ content: TrayContent) {
        interface.post { self.content = content; self.put() }
    }

    public func remove() {
        interface.post { self.take() }
    }

    /// A notification of the system's, from the icon: for what the person did just now and has to know.
    public func say(_ title: String, _ text: String) {
        interface.post { [self] in
            guard added else { return }
            var data = data()
            data.uFlags = UINT(NIF_INFO)
            data.dwInfoFlags = DWORD(NIIF_WARNING | NIIF_NOSOUND)
            func fill<T>(_ field: inout T, _ text: String) {
                withUnsafeMutableBytes(of: &field) { raw in
                    let buffer = raw.bindMemory(to: WCHAR.self)
                    for (index, unit) in text.utf16.prefix(buffer.count - 1).enumerated() { buffer[index] = unit }
                }
            }
            fill(&data.szInfoTitle, title); fill(&data.szInfo, text)
            if !Shell_NotifyIconW(DWORD(NIM_MODIFY), &data) { print("⚠️ 系统通知没发出去") }
        }
    }

    /// `remove`, at once: the program is about to end. On the interface thread.
    public func removeNow() { take() }

    // MARK: On the interface thread

    private func data() -> NOTIFYICONDATAW {
        var data = NOTIFYICONDATAW()
        data.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        data.hWnd = interface.window
        data.uID = Self.iconID
        return data
    }

    private func put() {
        guard let content else { return }
        var data = data()
        // NIF_SHOWTIP: with version 4 the system shows the hint only when asked to.
        data.uFlags = UINT(NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP)
        data.uCallbackMessage = Self.message
        data.hIcon = Self.icon()
        withUnsafeMutableBytes(of: &data.szTip) { raw in
            let buffer = raw.bindMemory(to: WCHAR.self)
            for (index, unit) in content.hint.utf16.prefix(buffer.count - 1).enumerated() { buffer[index] = unit }
        }
        // Asked, not remembered: TaskbarCreated also comes when the main screen's scale changes, with the icon still there.
        if Shell_NotifyIconW(DWORD(NIM_MODIFY), &data) { added = true; return }
        // Refused while the shell is not up yet, at sign-in: TaskbarCreated comes when it is.
        added = Shell_NotifyIconW(DWORD(NIM_ADD), &data)
        if added {
            data.uVersion = UINT(NOTIFYICON_VERSION_4)
            Shell_NotifyIconW(DWORD(NIM_SETVERSION), &data)
        }
    }

    private func take() {
        content = nil
        guard added else { return }
        var data = data()
        Shell_NotifyIconW(DWORD(NIM_DELETE), &data)
        added = false
    }

    /// Read the taskbar's theme separately from the application theme. Resource 1 is
    /// still the application icon. The two tray icons use shared handles like programIcon.
    private static func icon() -> HICON? {
        let width = GetSystemMetrics(SM_CXSMICON), height = GetSystemMetrics(SM_CYSMICON)
        let key = #"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"#
        var light: DWORD = 0, size = DWORD(MemoryLayout<DWORD>.size)
        let result = RegGetValueW(HKEY_CURRENT_USER, wide(key), wide("SystemUsesLightTheme"),
                                  DWORD(RRF_RT_REG_DWORD), nil, &light, &size)
        let resource = result == ERROR_SUCCESS && light != 0 ? 3 : 2
        if let icon = LoadImageW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: resource),
                                 UINT(IMAGE_ICON), width, height, UINT(LR_SHARED)) {
            return icon.assumingMemoryBound(to: HICON__.self)
        }
        return programIcon(width, height)
    }

    private func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        if added, message == UINT(WM_SETTINGCHANGE) || message == UINT(WM_THEMECHANGED) {
            put()
            return nil
        }
        if message == taskbarCreated {
            put()
            return 0
        }
        if message == UINT(WM_COMMAND) { choose(Int(wParam & 0xFFFF)); return 0 }
        guard message == Self.message else { return nil }
        switch UINT(truncatingIfNeeded: lParam) & 0xFFFF {
        case UINT(WM_CONTEXTMENU):
            // Version 4 gives the place in wParam, also when the menu was asked for with the keyboard.
            open(x: Int32(Int16(truncatingIfNeeded: wParam)), y: Int32(Int16(truncatingIfNeeded: wParam >> 16)))
        case UINT(WM_USER), UINT(WM_USER) | 1:                                       // NIN_SELECT, a click; NIN_KEYSELECT, Enter or Space
            engine.post { self.onOpen?() }
        default: break
        }
        return 0
    }

    private func open(x: Int32, y: Int32) {
        guard let items = content?.items, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        for (index, item) in items.enumerated() {
            if item.kind == .separator { AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil); continue }
            let flags = MF_STRING | (item.enabled ? 0 : MF_GRAYED) | (item.checked ? MF_CHECKED : 0)
            // "&" marks a shortcut letter in a menu; doubled it is itself.
            AppendMenuW(menu, UINT(flags), UINT_PTR(index + 1), wide(item.title.replacingOccurrences(of: "&", with: "&&")))
        }
        SetForegroundWindow(interface.window)                                       // otherwise a click elsewhere does not close it
        // The choice comes as WM_COMMAND after this returns (Swift sees TrackPopupMenu's answer as a Bool, so not from it).
        offered = items
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), x, y, 0, interface.window, nil)
        PostMessageW(interface.window, UINT(WM_NULL), 0, 0)
    }

    private func choose(_ number: Int) {
        guard offered.indices.contains(number - 1) else { return }
        let id = offered[number - 1].id
        guard !id.isEmpty else { return }
        engine.post { self.onAction?(id) }
    }
}
