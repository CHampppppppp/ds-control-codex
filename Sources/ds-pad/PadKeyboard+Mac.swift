// PadKeyboard+Mac.swift — what the floating keyboard (KeyboardPage, DSApp) needs of the Mac: the input sources and where the
// text cursor is.
import AppKit
import ApplicationServices
import Carbon
import DSConfig

extension KeyboardParts {
    /// The system's previous-source shortcut through the key path when it is on, else the Text Input Sources.
    static var thisMac: KeyboardParts {
        KeyboardParts(switchInput: { service in PadInputSources.previousSourceKeys().map { service.send($0) } ?? (PadInputSources.toggle() != nil) },
                      inputSource: { PadInputSources.current.map { ($0.name, $0.method) } ?? ("", false) },
                      caret: { (NSWorkspace.shared.frontmostApplication?.processIdentifier).flatMap(PadTextCaret.rect) })
    }
}

enum PadTextCaret {
    /// The caret's rectangle in the focused element of `pid`, or the element's frame when it is a field (not a whole
    /// document); accessibility coordinates.
    static func rect(_ pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let focused = value, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        var range: CFTypeRef?, bounds: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success, let range,
           AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
           let bounds, CFGetTypeID(bounds) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0, rect.height < 200, rect.minX > -10000 { return rect }
        }
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.height > 0, extent.height < 200 else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

/// X2: the system's input sources, for the 中/英 cap. Selecting one is the system's (Text Input Sources); nothing is
/// installed or enabled here.
enum PadInputSources {
    struct Source { let ref: TISInputSource; let id: String; let name: String; let method: Bool; let chinese: Bool }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
    static func make(_ source: TISInputSource) -> Source {
        let type = string(source, kTISPropertyInputSourceType) ?? ""
        var languages: [String] = []
        if let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) {
            languages = Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String] ?? []
        }
        return Source(ref: source, id: string(source, kTISPropertyInputSourceID) ?? "", name: string(source, kTISPropertyLocalizedName) ?? "",
                      method: type != (kTISTypeKeyboardLayout as String), chinese: languages.first?.hasPrefix("zh") == true)
    }
    static var current: Source? { TISCopyCurrentKeyboardInputSource().map { make($0.takeRetainedValue()) } }
    /// The enabled keyboard sources the user can select (a layout such as ABC, an input mode such as Pinyin).
    static func selectable() -> [Source] {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource,
                      kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return list.map(make)
    }
    /// The source 中/英 goes to from `current`: from a layout to an input method (a Chinese one first), from an input
    /// method back to a layout. Pure, for tests.
    static func next(from current: (method: Bool, id: String), among sources: [(id: String, method: Bool, chinese: Bool)]) -> String? {
        if current.method { return sources.first { !$0.method }?.id }
        return (sources.first { $0.method && $0.chinese } ?? sources.first { $0.method })?.id
    }
    /// The keys of the system's own「选择上一个输入法」shortcut (System Settings › Keyboard › Shortcuts › Input Sources,
    /// ⌃Space as shipped), when it is on. Pressing it through the key path is what a person's keyboard does, and the app
    /// in front takes the new source at once; `TISSelectInputSource` from another process is often not seen by an input
    /// method such as Pinyin until the app is activated again (12-08, half the TextEdit / Chrome runs).
    static func previousSourceKeys(_ hotkeys: [String: Any]? = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")) -> [CGKeyCode]? {
        guard let entry = hotkeys?["60"] as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
              let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [NSNumber], parameters.count == 3
        else { return nil }
        let code = parameters[1].intValue, flags = parameters[2].intValue
        guard code >= 0, code < 128 else { return nil }
        let modifiers: [(Int, CGKeyCode)] = [(0x40000, 59), (0x80000, 58), (0x100000, 55), (0x20000, 56)]
        return modifiers.filter { flags & $0.0 != 0 }.map(\.1) + [CGKeyCode(code)]
    }
    /// Switches; the source now, or nil when there is nothing to switch to.
    static func toggle() -> Source? {
        guard let now = current else { return nil }
        let all = selectable()
        guard let id = next(from: (now.method, now.id), among: all.map { ($0.id, $0.method, $0.chinese) }),
              let target = all.first(where: { $0.id == id }), TISSelectInputSource(target.ref) == noErr else { return nil }
        return target
    }
}
