// See include/CWinHID.h.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <setupapi.h>
#include <cfgmgr32.h>
#include <hidsdi.h>
#include <hidpi.h>
#include <bluetoothapis.h>
#include <stdlib.h>
#include <string.h>
#include "CWinHID.h"

typedef struct {
    HANDLE file;
    OVERLAPPED reading, writing;
    int pending;                    // a read was started and has not been collected yet
    DWORD inputLength;
    uint8_t buffer[2048];           // where the pending read puts its report: it must outlive the call that started it
} device_t;

static void copy_wide(uint16_t *into, size_t capacity, const wchar_t *from) {
    size_t index = 0;
    for (; from && from[index] && index + 1 < capacity; index++) into[index] = (uint16_t)from[index];
    into[index] = 0;
}

// The enumerator of the device above the HID interface: the bus it is really on.
static void parent_bus(DEVINST instance, uint16_t *into, size_t capacity) {
    DEVINST parent = 0;
    wchar_t id[MAX_DEVICE_ID_LEN + 1] = {0};
    into[0] = 0;
    if (CM_Get_Parent(&parent, instance, 0) != CR_SUCCESS) return;
    if (CM_Get_Device_IDW(parent, id, MAX_DEVICE_ID_LEN, 0) != CR_SUCCESS) return;
    wchar_t *slash = wcschr(id, L'\\');
    if (slash) *slash = 0;          // only the bus: what follows names the device (on Bluetooth, its address)
    copy_wide(into, capacity, id);
}

int32_t ds5_hid_enumerate(uint16_t vendor, ds5_hid_info *out, int32_t capacity) {
    GUID hid;
    HidD_GetHidGuid(&hid);
    HDEVINFO set = SetupDiGetClassDevsW(&hid, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return 0;
    int32_t count = 0;
    for (DWORD index = 0; count < capacity; index++) {
        SP_DEVICE_INTERFACE_DATA entry = { .cbSize = sizeof entry };
        if (!SetupDiEnumDeviceInterfaces(set, NULL, &hid, index, &entry)) break;
        DWORD needed = 0;
        SetupDiGetDeviceInterfaceDetailW(set, &entry, NULL, 0, &needed, NULL);
        if (needed == 0) continue;
        SP_DEVICE_INTERFACE_DETAIL_DATA_W *detail = calloc(1, needed);
        SP_DEVINFO_DATA node = { .cbSize = sizeof node };
        if (!detail) break;
        detail->cbSize = sizeof *detail;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &entry, detail, needed, NULL, &node)) { free(detail); continue; }

        ds5_hid_info info;
        memset(&info, 0, sizeof info);
        copy_wide(info.path, sizeof info.path / sizeof info.path[0], detail->DevicePath);
        // No access asked for: enough for the attributes and the lengths, and it works for interfaces the system
        // keeps to itself (keyboards, mice).
        HANDLE file = CreateFileW(detail->DevicePath, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        free(detail);
        if (file == INVALID_HANDLE_VALUE) continue;
        HIDD_ATTRIBUTES attributes = { .Size = sizeof attributes };
        if (HidD_GetAttributes(file, &attributes)) {
            info.vendor = attributes.VendorID;
            info.product = attributes.ProductID;
            info.version = attributes.VersionNumber;
        }
        if (info.vendor != vendor) { CloseHandle(file); continue; }
        PHIDP_PREPARSED_DATA parsed = NULL;
        if (HidD_GetPreparsedData(file, &parsed)) {
            HIDP_CAPS caps;
            if (HidP_GetCaps(parsed, &caps) == HIDP_STATUS_SUCCESS) {
                info.usagePage = caps.UsagePage;
                info.usage = caps.Usage;
                info.inputLength = caps.InputReportByteLength;
                info.outputLength = caps.OutputReportByteLength;
                info.featureLength = caps.FeatureReportByteLength;
            }
            HidD_FreePreparsedData(parsed);
        }
        wchar_t serial[128] = {0};
        if (HidD_GetSerialNumberString(file, serial, sizeof serial)) copy_wide(info.serial, 128, serial);
        CloseHandle(file);
        parent_bus(node.DevInst, info.parentBus, 32);
        out[count++] = info;
    }
    SetupDiDestroyDeviceInfoList(set);
    return count;
}

void *ds5_hid_open(const uint16_t *path, uint32_t *error) {
    HANDLE file = CreateFileW((const wchar_t *)path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                              OPEN_EXISTING, FILE_FLAG_OVERLAPPED, NULL);
    if (file == INVALID_HANDLE_VALUE) { if (error) *error = GetLastError(); return NULL; }
    device_t *device = calloc(1, sizeof *device);
    if (!device) { CloseHandle(file); if (error) *error = ERROR_OUTOFMEMORY; return NULL; }
    device->file = file;
    device->reading.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    device->writing.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    device->inputLength = sizeof device->buffer;
    PHIDP_PREPARSED_DATA parsed = NULL;
    if (HidD_GetPreparsedData(file, &parsed)) {
        HIDP_CAPS caps;
        if (HidP_GetCaps(parsed, &caps) == HIDP_STATUS_SUCCESS && caps.InputReportByteLength > 0 && caps.InputReportByteLength <= sizeof device->buffer) {
            device->inputLength = caps.InputReportByteLength;
        }
        HidD_FreePreparsedData(parsed);
    }
    if (error) *error = 0;
    return device;
}

void ds5_hid_close(void *opaque) {
    device_t *device = opaque;
    if (!device) return;
    CancelIoEx(device->file, NULL);
    if (device->pending) {
        DWORD count = 0;
        GetOverlappedResult(device->file, &device->reading, &count, TRUE);      // until the cancelled read has ended
    }
    CloseHandle(device->file);
    CloseHandle(device->reading.hEvent);
    CloseHandle(device->writing.hEvent);
    free(device);
}

int32_t ds5_hid_set_input_buffers(void *opaque, uint32_t count) {
    device_t *device = opaque;
    return device && HidD_SetNumInputBuffers(device->file, count) ? 1 : 0;
}

int32_t ds5_hid_read(void *opaque, uint8_t *into, int32_t capacity, uint32_t waitMs, uint32_t *error) {
    device_t *device = opaque;
    DWORD count = 0;
    if (error) *error = 0;
    if (!device) { if (error) *error = ERROR_INVALID_HANDLE; return -1; }
    if (!device->pending) {
        if (ReadFile(device->file, device->buffer, device->inputLength, &count, &device->reading)) goto done;
        DWORD failure = GetLastError();
        if (failure != ERROR_IO_PENDING) { if (error) *error = failure; return -1; }
        device->pending = 1;
    }
    DWORD waited = WaitForSingleObject(device->reading.hEvent, waitMs);
    if (waited == WAIT_TIMEOUT) return 0;
    device->pending = 0;
    if (waited != WAIT_OBJECT_0 || !GetOverlappedResult(device->file, &device->reading, &count, FALSE)) {
        if (error) *error = GetLastError();
        return -1;
    }
done:
    if ((int32_t)count > capacity) count = (DWORD)capacity;
    memcpy(into, device->buffer, count);
    return (int32_t)count;
}

int32_t ds5_hid_write(void *opaque, const uint8_t *bytes, int32_t count, uint32_t waitMs, uint32_t *error) {
    device_t *device = opaque;
    DWORD written = 0;
    if (error) *error = 0;
    if (!device) { if (error) *error = ERROR_INVALID_HANDLE; return -1; }
    if (WriteFile(device->file, bytes, (DWORD)count, &written, &device->writing)) return (int32_t)written;
    DWORD failure = GetLastError();
    if (failure != ERROR_IO_PENDING) { if (error) *error = failure; return -1; }
    if (WaitForSingleObject(device->writing.hEvent, waitMs) != WAIT_OBJECT_0) {
        CancelIoEx(device->file, &device->writing);
        GetOverlappedResult(device->file, &device->writing, &written, TRUE);
        if (error) *error = WAIT_TIMEOUT;
        return -1;
    }
    if (!GetOverlappedResult(device->file, &device->writing, &written, FALSE)) { if (error) *error = GetLastError(); return -1; }
    return (int32_t)written;
}

int32_t ds5_hid_get_feature(void *opaque, uint8_t *bytes, int32_t count, uint32_t *error) {
    device_t *device = opaque;
    if (error) *error = 0;
    if (device && HidD_GetFeature(device->file, bytes, (ULONG)count)) return 1;
    if (error) *error = GetLastError();
    return 0;
}

typedef struct {
    HCMNOTIFICATION notification;
    ds5_hid_changed changed;
    void *context;
} watch_t;

static DWORD CALLBACK notified(HCMNOTIFICATION notification, PVOID context, CM_NOTIFY_ACTION action, PCM_NOTIFY_EVENT_DATA data, DWORD size) {
    watch_t *watch = context;
    (void)notification; (void)size;
    if (action == CM_NOTIFY_ACTION_DEVICEINTERFACEARRIVAL || action == CM_NOTIFY_ACTION_DEVICEINTERFACEREMOVAL) {
        watch->changed(watch->context, action == CM_NOTIFY_ACTION_DEVICEINTERFACEARRIVAL, (const uint16_t *)data->u.DeviceInterface.SymbolicLink);
    }
    return ERROR_SUCCESS;
}

void *ds5_hid_watch(ds5_hid_changed changed, void *context, uint32_t *error) {
    watch_t *watch = calloc(1, sizeof *watch);
    if (!watch) { if (error) *error = ERROR_OUTOFMEMORY; return NULL; }
    watch->changed = changed;
    watch->context = context;
    CM_NOTIFY_FILTER filter;
    memset(&filter, 0, sizeof filter);
    filter.cbSize = sizeof filter;
    filter.FilterType = CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE;
    HidD_GetHidGuid(&filter.u.DeviceInterface.ClassGuid);
    CONFIGRET result = CM_Register_Notification(&filter, watch, notified, &watch->notification);
    if (error) *error = result;
    if (result != CR_SUCCESS) { free(watch); return NULL; }
    return watch;
}

void ds5_hid_unwatch(void *opaque) {
    watch_t *watch = opaque;
    if (!watch) return;
    CM_Unregister_Notification(watch->notification);       // waits for a callback that is running
    free(watch);
}

int32_t ds5_bluetooth_disconnect(uint64_t address) {
    const DWORD IOCTL_DISCONNECT = 0x41000C;               // IOCTL_BTH_DISCONNECT_DEVICE (bthioctl.h, in the driver kit)
    BLUETOOTH_FIND_RADIO_PARAMS parameters = {sizeof parameters};
    HANDLE radio = NULL;
    HBLUETOOTH_RADIO_FIND find = BluetoothFindFirstRadio(&parameters, &radio);
    int32_t done = 0;
    if (!find) return 0;
    do {
        DWORD count = 0;
        ULONGLONG device = address;
        if (DeviceIoControl(radio, IOCTL_DISCONNECT, &device, sizeof device, NULL, 0, &count, NULL)) done = 1;
        CloseHandle(radio);
    } while (BluetoothFindNextRadio(find, &radio));
    BluetoothFindRadioClose(find);
    return done;
}
