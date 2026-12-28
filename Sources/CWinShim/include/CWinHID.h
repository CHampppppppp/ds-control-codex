// HID from Swift (XP-203; first written and measured in prototype D, XP-006): SetupAPI, hid.dll and the configuration
// manager have structures of varying size and headers outside the WinSDK module, so each call the controller transport
// needs is one function here. What to send and what a report means is decided in Swift.
#ifndef CWINHID_H
#define CWINHID_H

#include <stdint.h>

/// One HID interface that is present. Strings are UTF-16 with a terminating zero.
typedef struct {
    uint16_t path[512];             // the device interface path, what CreateFileW opens
    uint16_t serial[128];           // HidD_GetSerialNumberString; on Bluetooth the device's address
    uint16_t parentBus[32];         // the enumerator of the parent device: "USB", "BTHENUM", ...
    uint16_t vendor, product, version;
    uint16_t usagePage, usage;
    uint16_t inputLength, outputLength, featureLength;   // the report lengths HidP_GetCaps gives, report id included
} ds5_hid_info;

/// Every present HID interface of `vendor`. Returns how many were written, at most `capacity`.
int32_t ds5_hid_enumerate(uint16_t vendor, ds5_hid_info *out, int32_t capacity);

/// Opens for reading and writing, shared with other programs, for overlapped I/O. NULL and `*error` when it fails.
/// One thread may read while another writes; closing needs both to be done.
void *ds5_hid_open(const uint16_t *path, uint32_t *error);
/// Cancels what is pending, waits for it to end, closes every handle the device holds.
void ds5_hid_close(void *device);
/// HidD_SetNumInputBuffers: how many input reports the system keeps for this handle. 1 when it took it.
int32_t ds5_hid_set_input_buffers(void *device, uint32_t count);

/// The next input report, report id first. The number of bytes; 0 when none came within `waitMs` (the read stays
/// pending and the next call goes on waiting for it); -1 and `*error` when the read failed (the device is gone).
int32_t ds5_hid_read(void *device, uint8_t *into, int32_t capacity, uint32_t waitMs, uint32_t *error);
/// WriteFile of exactly `count` bytes, report id first. The number of bytes written, or -1 and `*error`.
/// HidD_SetOutputReport is not here on purpose: over Bluetooth it answers success and the controller does nothing.
int32_t ds5_hid_write(void *device, const uint8_t *bytes, int32_t count, uint32_t waitMs, uint32_t *error);
/// HidD_GetFeature: `bytes[0]` is the report id on the way in. 1 when it succeeded.
int32_t ds5_hid_get_feature(void *device, uint8_t *bytes, int32_t count, uint32_t *error);

/// Arrival and removal of HID interfaces (CM_Register_Notification). `changed` runs on a thread of the system's.
typedef void (*ds5_hid_changed)(void *context, int32_t arrived, const uint16_t *path);
void *ds5_hid_watch(ds5_hid_changed changed, void *context, uint32_t *error);
/// Waits for a callback that is running; not from inside one.
void ds5_hid_unwatch(void *watch);

/// Ends the Bluetooth connection of the device with this address; it stays paired. 0 when no radio could.
int32_t ds5_bluetooth_disconnect(uint64_t address);

#endif
