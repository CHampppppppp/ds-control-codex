// XP-314: the App's end of the helper for administrators' windows (CElevated.h). While such a window is in front, what
// the injector sends goes through the helper when it is installed and running; otherwise the window stays out of
// reach, as before, and the injector says so.
import CElevated
import Foundation
import WinSDK

final class ElevatedLink {
    /// How long after a failed try the helper is tried again.
    static let retry: UInt64 = 5000
    private let installed: Bool
    private var link: UnsafeMutableRawPointer?, nextTry: UInt64 = 0

    init() {
        var path = [UInt16](repeating: 0, count: Int(MAX_PATH))
        installed = dse_helper_path(&path, UInt32(path.count)) == 0
            && GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES
    }

    /// Connected now, or just now.
    var ready: Bool {
        if link != nil { return true }
        guard installed, GetTickCount64() >= nextTry else { return false }
        link = dse_connect()
        if link == nil { nextTry = GetTickCount64() + Self.retry }
        return link != nil
    }

    /// All of them sent; false when the helper refused or is gone (then it is tried again later).
    func send(_ events: [RawInput]) -> Bool {
        guard let link else { return false }
        var start = 0
        while start < events.count {
            let part = events[start..<min(start + Int(DSE_MAX_EVENTS), events.count)].map(Self.event)
            let answer = part.withUnsafeBufferPointer { dse_send(link, $0.baseAddress, Int32($0.count)) }
            if answer == 0 { dse_close(link); self.link = nil; nextTry = GetTickCount64() + Self.retry; return false }
            guard answer == DSE_SENT else { return false }
            start += part.count
        }
        return true
    }

    static func event(_ raw: RawInput) -> dse_event {
        switch raw {
        case .key(let scan, let down): dse_event(kind: 1, down: down ? 1 : 0, code: scan, a: 0, b: 0)
        case .unit(let unit, let down): dse_event(kind: 2, down: down ? 1 : 0, code: unit, a: 0, b: 0)
        case .move(let x, let y): dse_event(kind: 3, down: 0, code: 0, a: x, b: y)
        case .button(let button, let down):
            dse_event(kind: 4, down: down ? 1 : 0, code: button == .left ? 0 : button == .right ? 1 : 2, a: 0, b: 0)
        case .wheel(let amount, let horizontal): dse_event(kind: 5, down: 0, code: horizontal ? 1 : 0, a: amount, b: 0)
        }
    }
}
