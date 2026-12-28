// PlatformHost on macOS, the desktop (XP-109): PlatformMac's screens, front application and session events under the
// name shared code imports. Windows has none of these yet (PlatformWindows, P2), so only macOS code may ask.
//
import PAL
import PlatformMac

extension PlatformHost {
    public static let screens: any Screens = MacScreens.shared
    public static let foregroundApp: any ForegroundApp = MacForegroundApp.shared
    public static let sessionEvents: any SessionEvents = MacSessionEvents.shared
}
