// The clipboard for the Agent (XP-305): read, write, and one paste that leaves the person's clipboard as it was. On the
// engine; the clipboard belongs to nobody for longer than a call.
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsClipboard {
    public struct Content: Equatable, Sendable {
        public var text: String?, files: [String] = [], image = false, other = false
        /// A password manager asked that nobody keeps or reads it.
        public var concealed = false
        public init(text: String? = nil, files: [String] = [], image: Bool = false, other: Bool = false, concealed: Bool = false) {
            self.text = text; self.files = files; self.image = image; self.other = other; self.concealed = concealed
        }
    }
    private static let private_ = RegisterClipboardFormatW(wide("ExcludeClipboardContentFromMonitorProcessing"))
    private static let history = RegisterClipboardFormatW(wide("CanIncludeInClipboardHistory")), cloud = RegisterClipboardFormatW(wide("CanUploadToCloudClipboard"))
    private let interface: WindowsInterface
    public init(interface: WindowsInterface) { self.interface = interface }

    /// Another program may have it open: a few tries, some hundredths of a second in all.
    private func open<T>(_ work: () -> T) -> T? {
        for attempt in 0..<6 {
            if attempt > 0 { Sleep(10) }
            guard OpenClipboard(interface.window) else { continue }
            defer { CloseClipboard() }
            return work()
        }
        return nil
    }
    private static func bytes(_ format: UINT) -> Data? {
        guard let handle = GetClipboardData(format), let memory = GlobalLock(handle) else { return nil }
        defer { GlobalUnlock(handle) }
        return Data(bytes: memory, count: Int(GlobalSize(handle)))
    }
    private static func put(_ data: Data, _ format: UINT) -> Bool {
        guard let handle = GlobalAlloc(UINT(GMEM_MOVEABLE), SIZE_T(max(1, data.count))), let memory = GlobalLock(handle) else { return false }
        data.copyBytes(to: memory.assumingMemoryBound(to: UInt8.self), count: data.count)
        GlobalUnlock(handle)
        if SetClipboardData(format, handle) != nil { return true }       // it is the system's now
        GlobalFree(handle)
        return false
    }
    private static func text(_ data: Data) -> String {
        data.withUnsafeBytes { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }
    }

    public func read() -> Content {
        open {
            // The second is what password managers set: kept out of the history because it is a secret.
            if IsClipboardFormatAvailable(Self.private_) || Self.bytes(Self.history).map({ $0.prefix(4).allSatisfy { $0 == 0 } }) == true { return Content(concealed: true) }
            var content = Content()
            if let text = Self.bytes(UINT(CF_UNICODETEXT)).map(Self.text), !text.isEmpty { content.text = text }
            if let drop = GetClipboardData(UINT(CF_HDROP)) {
                let files = drop.assumingMemoryBound(to: HDROP__.self)
                for index in 0..<DragQueryFileW(files, 0xFFFF_FFFF, nil, 0) {
                    var path = [WCHAR](repeating: 0, count: Int(DragQueryFileW(files, index, nil, 0)) + 1)
                    DragQueryFileW(files, index, &path, UINT(path.count))
                    content.files.append(String(decoding: path.dropLast(), as: UTF16.self))
                }
            }
            if content.text == nil {
                content.image = IsClipboardFormatAvailable(UINT(CF_DIB)) || IsClipboardFormatAvailable(UINT(CF_BITMAP))
                content.other = !content.image && content.files.isEmpty && CountClipboardFormats() > 0
            }
            return content
        } ?? Content(other: true)
    }

    public func write(_ text: String) -> Bool { open { EmptyClipboard() && Self.put(Self.data(text), UINT(CF_UNICODETEXT)) } ?? false }
    private static func data(_ text: String) -> Data {
        wide(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")).withUnsafeBytes { Data($0) }
    }

    /// `text` on the clipboard for as long as `paste` takes, kept out of its history. The returned work puts back what was
    /// there, unless somebody else wrote it meanwhile; nil when the clipboard was not to be had.
    public func lend(_ text: String) -> (() -> Void)? {
        // Handles of the graphics system are no memory; for a picture the system makes them again from the bytes.
        let graphics: Set<UINT> = [UINT(CF_BITMAP), UINT(CF_PALETTE), UINT(CF_METAFILEPICT), UINT(CF_ENHMETAFILE), UINT(CF_OWNERDISPLAY), UINT(CF_DSPBITMAP), UINT(CF_DSPMETAFILEPICT), UINT(CF_DSPENHMETAFILE)]
        var kept: [(UINT, Data)] = []
        let written = open { () -> Bool in
            var format = EnumClipboardFormats(0)
            while format != 0 {
                if !graphics.contains(format), let data = Self.bytes(format) { kept.append((format, data)) }
                format = EnumClipboardFormats(format)
            }
            guard EmptyClipboard(), Self.put(Self.data(text), UINT(CF_UNICODETEXT)) else { return false }
            for format in [Self.private_, Self.history, Self.cloud] { _ = Self.put(Data(count: 4), format) }
            return true
        }
        guard written == true else { return nil }
        let ours = GetClipboardSequenceNumber()
        return { [self] in
            guard GetClipboardSequenceNumber() == ours else { return }
            _ = open {
                EmptyClipboard()
                for (format, data) in kept { _ = Self.put(data, format) }
            }
        }
    }
}
