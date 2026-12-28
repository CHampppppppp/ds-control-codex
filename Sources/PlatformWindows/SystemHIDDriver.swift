// The system calls behind WindowsHID, through CWinShim (XP-203).
import CWinShim
import Foundation
import PAL

struct SystemHIDDriver: HIDDriver {
    let vendor: Int

    func interfaces() -> [HIDInterface] {
        let most = 64
        var found = [ds5_hid_info](repeating: ds5_hid_info(), count: most)
        let count = Int(ds5_hid_enumerate(UInt16(truncatingIfNeeded: vendor), &found, Int32(most)))
        return found.prefix(count).map { info in
            HIDInterface(path: text(info.path), vendor: Int(info.vendor), product: Int(info.product),
                         usagePage: Int(info.usagePage), usage: Int(info.usage),
                         inputLength: Int(info.inputLength), outputLength: Int(info.outputLength), featureLength: Int(info.featureLength),
                         serial: text(info.serial), bus: text(info.parentBus))
        }
    }

    /// A C array of UTF-16 with a terminating zero.
    private func text<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { raw in
            String(decoding: raw.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
        }
    }

    func open(_ path: String) -> (any HIDFile)? {
        var error: UInt32 = 0
        guard let device = (Array(path.utf16) + [0]).withUnsafeBufferPointer({ ds5_hid_open($0.baseAddress, &error) }) else { return nil }
        // What the system keeps while the reading thread is held up: 64 are a quarter of a second over USB.
        _ = ds5_hid_set_input_buffers(device, 64)
        return SystemHIDFile(device)
    }

    func disconnect(_ address: String) -> Bool {
        UInt64(address, radix: 16).map { ds5_bluetooth_disconnect($0) == 1 } ?? false
    }

    private final class Changed: Sendable {
        let call: @Sendable () -> Void
        init(_ call: @escaping @Sendable () -> Void) { self.call = call }
    }
    func watch(_ changed: @escaping @Sendable () -> Void) -> (() -> Void)? {
        let context = Unmanaged.passRetained(Changed(changed))
        var error: UInt32 = 0
        guard let watch = ds5_hid_watch({ context, _, _ in Unmanaged<Changed>.fromOpaque(context!).takeUnretainedValue().call() },
                                        context.toOpaque(), &error) else {
            context.release()
            print("⚠️ HID 插拔通知没有注册成：\(error)")
            return nil
        }
        return { ds5_hid_unwatch(watch); context.release() }
    }
}

private final class SystemHIDFile: HIDFile, @unchecked Sendable {
    private let device: UnsafeMutableRawPointer
    init(_ device: UnsafeMutableRawPointer) { self.device = device }

    func read(milliseconds: UInt32) -> HIDRead {
        var error: UInt32 = 0, count: Int32 = 0
        let bytes = [UInt8](unsafeUninitializedCapacity: 2048) { buffer, initialized in
            count = ds5_hid_read(device, buffer.baseAddress, Int32(buffer.count), milliseconds, &error)
            initialized = Int(max(0, count))
        }
        return count < 0 ? .failed(error) : count == 0 ? .nothing : .report(bytes)
    }
    func write(_ bytes: [UInt8]) -> HIDResult {
        var error: UInt32 = 0
        return ds5_hid_write(device, bytes, Int32(bytes.count), 1000, &error) < 0 ? HIDResult(bitPattern: max(error, 1)) : HIDCode.success
    }
    func feature(_ id: UInt8, length: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: max(length, 1)), error: UInt32 = 0
        bytes[0] = id
        return ds5_hid_get_feature(device, &bytes, Int32(bytes.count), &error) == 1 ? bytes : nil
    }
    func close() { ds5_hid_close(device) }
}
