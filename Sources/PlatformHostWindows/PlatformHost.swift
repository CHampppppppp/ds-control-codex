// PlatformHost on Windows (XP-103): the platform of the system being built, under the one name the shared targets can
// import on every system (Package.swift picks this folder outside macOS and Sources/PlatformHostMac on macOS).
//
// PlatformWindows does not exist yet, so what this side needs now is written here, as stand-ins with known limits:
// - audio files: PCM WAV only (WAVDecode.swift). Media Foundation, for m4a, mp3 and the rest, comes with XP-110.
// - the local channel to the App: named pipes (LocalPipe.swift, XP-114).
import Foundation
import PAL
import WinSDK

public enum PlatformHost {
    public static let audioDecode: any AudioDecode = WindowsAudioDecode()
    /// XP-114: named pipes (LocalPipe.swift). There is no App on Windows yet, so nobody listens and dsctl answers what
    /// it can from the configuration file, as it does on macOS when the App is not running.
    public static let localSocket: any LocalSocketClient = PipeClient()
    public static let localServer: any LocalSocketServer = PipeServer()
    /// Windows has no SIGPIPE: a write to a closed pipe fails with an error already.
    public static func ignoreBrokenPipes() {}
    /// Standard input and output as bytes: the C runtime opens them in text mode, which turns 0x0A into 0x0D 0x0A on
    /// the way out and stops at 0x1A on the way in. A native messaging frame starts with its length in binary.
    public static func binaryStandardIO() {
        _ = _setmode(0, _O_BINARY)
        _ = _setmode(1, _O_BINARY)
    }
    /// The process that started this one (for the native messaging host: the browser), nil when it cannot be told.
    public static func parentProcessID() -> Int32? {
        let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        guard let snapshot, snapshot != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        let me = GetCurrentProcessId()
        guard Process32FirstW(snapshot, &entry) else { return nil }
        repeat {
            if entry.th32ProcessID == me { return Int32(bitPattern: entry.th32ParentProcessID) }
        } while Process32NextW(snapshot, &entry)
        return nil
    }
}
