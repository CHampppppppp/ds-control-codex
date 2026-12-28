// XP-310 (maintainer 2026-12-23): usbip-win2 comes with DS Control and is installed when the person asks for it in the
// app. It is the driver behind DS Control's own USB keyboard (Doubao takes no other keys) and Bluetooth microphone.
//
// One version, checked by its SHA-256 here and when the package is made (scripts/win/usbip.ps1). Its installer always
// wants a restart: `/NORESTART` keeps it from restarting the computer by itself.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PlatformWindows
import WinSDK

package enum WindowsVoiceDriver {
    package static let file = "USBip-0.9.8.1-x64.exe"
    package static let sha256 = "38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a"
    /// Only the driver and its tool: no program, no icons. A window shows the progress.
    static let arguments = "/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /RESTARTEXITCODE=3010 /TYPE=compact /NOICONS"
    /// Beside the program, as build-app.ps1 puts it.
    static var installer: String { (WindowsProgram.path as NSString).deletingLastPathComponent + "\\drivers\\" + file }

    /// `installed`: when its tool was put there, nil when it is not; `boot`: when Windows started; `up`: for how long DS
    /// Control has been running (the keyboard takes a few seconds to connect).
    package static func state(doubao: Bool, installed: Date?, keyboard: Bool, boot: Date, up: Double) -> VoiceDriver.State {
        if !doubao { return .notNeeded }
        if keyboard { return .ready }
        guard let installed else { return .missing }
        if installed > boot { return .restart }
        return up < 20 ? .connecting : .failed
    }

    package static func use(desk: WindowsDesk) {
        let started = GetTickCount64()
        // The guide asks four times a second, and the answer is in Doubao's files: read again after 2 s. On the engine.
        var read: (at: UInt64, keys: DoubaoKeys?)?
        let doubao = { () -> DoubaoKeys? in
            let now = GetTickCount64()
            if let read, now - read.at < 2000 { return read.keys }
            let keys = DoubaoKeys.current()
            read = (now, keys)
            return keys
        }
        VoiceDriver.shared.environment.state = { [weak desk] in
            let since = Double(GetTickCount64()) / 1000
            return state(doubao: doubao() != nil,
                         installed: (try? FileManager.default.attributesOfItem(atPath: WindowsUSBIPMicrophone.tool))?[.creationDate] as? Date,
                         keyboard: desk?.voiceKeyboardReady ?? false, boot: Date(timeIntervalSinceNow: -since), up: since - Double(started) / 1000)
        }
        VoiceDriver.shared.environment.keys = { DoubaoKeys.pressed(Configuration.live, doubao: doubao()) }
        VoiceDriver.shared.environment.install = { install(installer) }
        VoiceDriver.shared.environment.restart = { WindowsRelaunch.restartComputer() }
    }

    /// Waits for it to end. The file cannot be changed or replaced from the check until then: it stays open.
    static func install(_ path: String, sha256: String = sha256, run: (String) -> UInt32? = elevated, after: () -> Void = openAfterRestart) -> VoiceDriver.Problem? {
        let file = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil)
        }
        guard let file, file != INVALID_HANDLE_VALUE else { print("语音键盘驱动：打不开 \(path)（\(GetLastError())）"); return .failed }
        defer { CloseHandle(file) }
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 1 << 20), read: DWORD = 0
        repeat {
            guard ReadFile(file, &buffer, DWORD(buffer.count), &read, nil) else { return .failed }
            hasher.update(buffer[..<Int(read)])
        } while read > 0
        guard SHA256.hexadecimal(hasher.finalize()) == sha256 else { print("语音键盘驱动：安装程序不是原来那个，没有运行"); return .failed }
        guard let code = run(path) else { print("语音键盘驱动：没有得到管理员同意"); return .declined }
        print("语音键盘驱动：安装程序结束（\(code)）")
        guard code == 0 || code == 3010 else { return .failed }
        after()
        return nil
    }

    /// Its exit code; nil when the person said no to Windows' administrator question.
    private static func elevated(_ path: String) -> UInt32? {
        let initialized = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue) | DWORD(COINIT_DISABLE_OLE1DDE.rawValue)) >= 0
        defer { if initialized { CoUninitialize() } }
        return path.withCString(encodedAs: UTF16.self) { path in
            arguments.withCString(encodedAs: UTF16.self) { arguments in
                "runas".withCString(encodedAs: UTF16.self) { verb in
                    var info = SHELLEXECUTEINFOW()
                    info.cbSize = DWORD(MemoryLayout<SHELLEXECUTEINFOW>.size)
                    info.fMask = ULONG(SEE_MASK_NOCLOSEPROCESS) | ULONG(SEE_MASK_NOASYNC)
                    info.lpVerb = verb; info.lpFile = path; info.lpParameters = arguments; info.nShow = SW_SHOWNORMAL
                    guard ShellExecuteExW(&info), let process = info.hProcess else {
                        let error = GetLastError()
                        return error == DWORD(ERROR_CANCELLED) ? nil : error == 0 ? 1 : error
                    }
                    defer { CloseHandle(process) }
                    WaitForSingleObject(process, INFINITE)
                    var code: DWORD = 1
                    GetExitCodeProcess(process, &code)
                    return code
                }
            }
        }
    }

    /// Windows opens DS Control once at the next sign-in, so that the guide goes on where it was. The packaged program only.
    private static func openAfterRestart() {
        guard WindowsProgram.version != nil else { return }
        WindowsLoginItem.openOnce()
    }
}
