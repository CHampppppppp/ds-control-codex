// PICK-EGO state/adapters/app (F32, device report 2026-12-03): is anything of another app on top of a page's real-click
// point? Only what would really receive the click counts. The primary answer is the accessibility hit test at the
// point (what the window server sends the click to, as on the native D1 path); the window list is the reported
// fallback when that test gives no answer, and there only normal windows (layer 0) count: the Dock's transparent
// full-screen window (layer 20) and other system overlays do not take clicks there.
import CoreGraphics
import Foundation

// XP-113: the point types and the decision are PickCore's (PickPoint.swift); the macOS window list stays here.
extension PickCover {
    /// The window-list fallback: the owner of the frontmost normal (layer 0), visible window under `point`, skipping
    /// this App's own windows. `windows` is `CGWindowListCopyWindowInfo`'s list, front to back.
    static func topNormalWindow(in windows: [[String: Any]], at point: CGPoint, ownPid: pid_t) -> (pid: pid_t, name: String?)? {
        for window in windows {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict), bounds.contains(point) else { continue }
            return (pid, window[kCGWindowOwnerName as String] as? String)
        }
        return nil
    }
}
