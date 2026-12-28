// Whether the person is using the mouse or the keyboard (XP-305): the Agent waits for them. Raw input, which names the
// device something came from; what programs send, this one included, comes from none. Only that something happened is
// passed on, never what.
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsPerson: @unchecked Sendable {
    /// The pointer reports up to thousands of times a second.
    static let every: ULONGLONG = 50
    private let engine: any EngineLoop, heard: () -> Void
    private var last: ULONGLONG = 0                                 // interface thread only

    /// `heard` on the engine, for as long as this is kept.
    public init(interface: WindowsInterface, engine: any EngineLoop, heard: @escaping () -> Void) {
        self.engine = engine; self.heard = heard
        interface.post { [weak self] in
            guard let self else { return }
            interface.parts.append { [weak self] message, _, lParam in
                if message == UINT(WM_INPUT) { self?.look(lParam) }
                return nil
            }
            var devices = [UInt16(2), 6].map { RAWINPUTDEVICE(usUsagePage: 1, usUsage: $0, dwFlags: DWORD(RIDEV_INPUTSINK), hwndTarget: interface.window) }
            RegisterRawInputDevices(&devices, UINT(devices.count), UINT(MemoryLayout<RAWINPUTDEVICE>.size))
        }
    }
    private func look(_ lParam: LPARAM) {
        let now = GetTickCount64()
        guard now - last >= Self.every else { return }
        var header = RAWINPUTHEADER(), size = UINT(MemoryLayout<RAWINPUTHEADER>.size)
        guard GetRawInputData(HRAWINPUT(bitPattern: Int(lParam)), UINT(RID_HEADER), &header, &size, UINT(MemoryLayout<RAWINPUTHEADER>.size)) != UINT.max,
              header.hDevice != nil else { return }
        last = now
        engine.post(heard)
    }
}
