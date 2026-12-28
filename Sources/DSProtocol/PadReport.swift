// Which input report is which (XP-107). Both links end in the same 64-byte state block (report id 1 first, the USB
// 0x01 layout), which `InputReport.parse` reads. What decides is the report id and the link, never the length: on
// Bluetooth, Windows pads the short report 0x01 to the full 78 bytes too (gate.md, XP-006).

import PAL

package enum PadReport {
    /// USB report 0x01: the 64 bytes with their id, or the 63 after it when the system took the id off.
    package static func usbState(reportID: UInt32, bytes: [UInt8]) -> [UInt8]? {
        guard reportID == 1 else { return nil }
        if bytes.count == 64, bytes[0] == 1 { return bytes }
        return bytes.count == 63 ? [1] + bytes : nil
    }

    /// Bluetooth report 0x31, checked (length, checksum) and a control frame rather than microphone audio: its state
    /// block under the USB layout.
    package static func bluetoothState(reportID: UInt32, bytes packet: [UInt8]) -> [UInt8]? {
        guard reportID == UInt32(BluetoothReport.id), BluetoothReport.validInput(packet), packet[1] & 0x0f == 1 else { return nil }
        return [1] + Array(packet[2..<65])
    }

    /// The state block of a report from either link, or nil for one that carries none.
    package static func state(_ report: HIDInputReport) -> [UInt8]? {
        report.transport == .usb ? usbState(reportID: report.reportID, bytes: report.bytes)
                                 : bluetoothState(reportID: report.reportID, bytes: report.bytes)
    }

    /// On Bluetooth, report 0x01 is the short report a controller sends until its calibration (feature report 0x05)
    /// was read, and again after it was switched off and on: sticks and buttons in another layout, no touchpad, no
    /// motion. It is never state; seeing it after full reports means the controller started over.
    package static func isShortBluetooth(_ report: HIDInputReport) -> Bool {
        report.transport == .bluetooth && report.type == .input && report.reportID == 1
    }
}
