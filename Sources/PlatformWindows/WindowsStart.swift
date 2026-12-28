// The Windows half of PAL's LoginItem and Relaunch (XP-208): starting with the session, and starting again.
import Foundation
import PAL
import WinSDK

/// An entry in the user's own Run key. Task Manager and Settings keep beside it whether the user switched it off there.
public final class WindowsLoginItem: LoginItem {
    static let run = #"Software\Microsoft\Windows\CurrentVersion\Run"#
    static let approved = #"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"#
    private let name: String, command: String, root: String

    /// `root`: a key of the current user to work under; empty, except in tests.
    public init(name: String = "DS Control", program: String = WindowsProgram.path, arguments: String = "--background", root: String = "") {
        self.name = name; command = "\"\(program)\" \(arguments)"; self.root = root
    }

    /// An entry of another copy of the program is not this one's.
    public var state: LoginItemState {
        guard let entry = value(Self.run, DWORD(RRF_RT_REG_SZ)),
              String(decoding: entry.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }.prefix { $0 != 0 }, as: UTF16.self).lowercased() == command.lowercased()
        else { return .off }
        // Its first byte is odd for one that was switched off.
        return value(Self.approved, DWORD(RRF_RT_REG_BINARY))?.first.map { $0 & 1 == 1 } == true ? .offBySystem : .on
    }
    public func set(_ on: Bool) -> LoginItemState {
        let text = wide(command)
        if on { RegSetKeyValueW(HKEY_CURRENT_USER, wide(root + Self.run), wide(name), DWORD(REG_SZ), text, DWORD(text.count * 2)) }
        else { RegDeleteKeyValueW(HKEY_CURRENT_USER, wide(root + Self.run), wide(name)) }
        return state
    }
    /// Once, at the next sign-in (after a restart the person chose): Windows takes the entry away as it runs it.
    @discardableResult public static func openOnce(name: String = "DS Control", program: String = WindowsProgram.path, root: String = "") -> Bool {
        let text = wide("\"\(program)\"")
        return RegSetKeyValueW(HKEY_CURRENT_USER, wide(root + run + "Once"), wide(name), DWORD(REG_SZ), text, DWORD(text.count * 2)) == ERROR_SUCCESS
    }
    /// The page of Settings with every program that starts with the session.
    @discardableResult public static func openSettings() -> Bool { WindowsPanels.start("ms-settings:startupapps", nil) }

    private func value(_ key: String, _ kind: DWORD) -> Data? {
        var size: DWORD = 0
        guard RegGetValueW(HKEY_CURRENT_USER, wide(root + key), wide(name), kind, nil, nil, &size) == ERROR_SUCCESS, size > 0 else { return nil }
        var data = Data(count: Int(size))
        let result = data.withUnsafeMutableBytes { RegGetValueW(HKEY_CURRENT_USER, wide(root + key), wide(name), kind, nil, $0.baseAddress, &size) }
        return result == ERROR_SUCCESS ? data.prefix(Int(size)) : nil
    }
}

/// The new one is started at once and waits for this one to end, before it does anything else (`waitForPrevious`).
public final class WindowsRelaunch: Relaunch {
    static let flag = "--after"
    /// How long it waits: a quit that was cancelled never opens a second one later.
    static let patience: DWORD = 20_000
    public init() {}

    public func relaunchAfterExit() -> Bool {
        let given = Self.without(Array(CommandLine.arguments.dropFirst())).filter { $0 != "--background" } + [Self.flag, "\(GetCurrentProcessId())"]
        // Through the shell: a program with uiAccess cannot be started any other way (XP-009).
        return WindowsPanels.start(WindowsProgram.path, given.map(Self.quoted).joined(separator: " "))
    }
    /// The whole computer, only when the person asked for it. Programs with unsaved work are asked first (no /f).
    public static func restartComputer() -> Bool {
        (try? WindowsChild.start((ProcessInfo.processInfo.environment["SystemRoot"] ?? #"C:\Windows"#) + #"\System32\shutdown.exe"#, ["/r", "/t", "0"])) != nil
    }
    /// At the very start. False when the one before is still there: this one quits.
    public static func waitForPrevious(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let at = arguments.firstIndex(of: flag), let process = arguments.dropFirst(at + 1).first.flatMap({ DWORD($0) }),
              let previous = OpenProcess(DWORD(SYNCHRONIZE), false, process) else { return true }
        defer { CloseHandle(previous) }
        return WaitForSingleObject(previous, patience) == WAIT_OBJECT_0
    }
    static func without(_ arguments: [String]) -> [String] {
        guard let at = arguments.firstIndex(of: flag) else { return arguments }
        return Array(arguments[..<at] + arguments[at...].dropFirst(2))
    }
    /// As CommandLineToArgvW reads it back.
    static func quoted(_ argument: String) -> String {
        var text = "\"", slashes = 0
        for character in argument {
            if character == "\\" { slashes += 1; continue }
            text += String(repeating: "\\", count: character == "\"" ? slashes * 2 + 1 : slashes) + String(character)
            slashes = 0
        }
        return text + String(repeating: "\\", count: slashes * 2) + "\""
    }
}
