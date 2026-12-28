// What the window in front types in, and where its text cursor is (XP-210, the floating keyboard).
import CWinShim
import Foundation

public enum WindowsLanguage {
    /// The language's name, and whether an input method turns what is typed into Chinese now.
    public static func current() -> (name: String, method: Bool) {
        var name = [wchar_t](repeating: 0, count: 128)
        let method = ds5_input_language(&name, 128) == 2
        return (String(decodingCString: name, as: UTF16.self), method)
    }
    /// 中/英 in the window in front: a Chinese input method is told by a tap of Shift, as people do; from another language it
    /// is changed to. False when there is nothing to change to.
    public static func toggle(shift: () -> Bool) -> Bool {
        var name = [wchar_t](repeating: 0, count: 128)
        return ds5_input_language(&name, 128) != 0 ? shift() : ds5_input_chinese() != 0
    }
    /// The text cursor of the window in front, in desktop pixels; many programs do not say.
    public static func caret() -> CGRect? {
        var left: Int32 = 0, top: Int32 = 0, right: Int32 = 0, bottom: Int32 = 0
        guard ds5_caret(&left, &top, &right, &bottom) != 0 else { return nil }
        return CGRect(x: Double(left), y: Double(top), width: Double(right - left), height: Double(bottom - top))
    }
}
