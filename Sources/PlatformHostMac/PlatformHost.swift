// PlatformHost on macOS (XP-103): the platform of the system being built, under the one name the shared targets can
// import on every system (Package.swift picks this folder on macOS and Sources/PlatformHostWindows elsewhere).
//
// It is for the shared code that is not handed its platform by a composition root: DSConfig, which the App, dsctl and
// the tests all use, reads audio files; dsctl asks the App over a local socket. Everything here is PlatformMac's.
//
import Foundation
import PAL
import PlatformMac

public enum PlatformHost {
    /// AVFoundation, as DSConfig used it before.
    public static let audioDecode: any AudioDecode = MacAudioDecode()
    /// The local socket dsctl asks the App over.
    public static let localSocket: any LocalSocketClient = MacLocalSocket()
    /// A write to a closed socket or pipe fails instead of stopping the process (SIGPIPE ignored).
    public static func ignoreBrokenPipes() { MacLocalSocket.ignoreBrokenPipes() }
    /// XP-114: the App's end of the local channel (a Unix socket only this user can open).
    public static let localServer: any LocalSocketServer = MacLocalSocketServer()
    /// macOS opens standard input and output as bytes already.
    public static func binaryStandardIO() {}
    /// The process that started this one (for the native messaging host: the browser).
    public static func parentProcessID() -> Int32? { MacLocalSocket.parentProcessID() }
}
