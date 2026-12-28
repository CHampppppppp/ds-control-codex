// The microphone switches in Settings › Privacy & security › Microphone: for the whole computer (an administrator's),
// for this account, and for programs that are not from the Store. Any one off and a program hears silence.
import Foundation
import WinSDK

public enum WindowsPrivacy {
    private static let place = #"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone"#

    /// The page's word: `authorized`, or `denied` when a switch is off.
    public static var microphone: String {
        let switches = [(HKEY_LOCAL_MACHINE, place), (HKEY_CURRENT_USER, place), (HKEY_CURRENT_USER, place + #"\NonPackaged"#)]
        return switches.contains { value($0.0, $0.1) == "Deny" } ? "denied" : "authorized"
    }

    private static func value(_ root: HKEY?, _ key: String) -> String? {
        var units = [UInt16](repeating: 0, count: 16), size = DWORD(units.count * 2)
        guard RegGetValueW(root, wide(key), wide("Value"), DWORD(RRF_RT_REG_SZ), nil, &units, &size) == ERROR_SUCCESS else { return nil }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}
