// See include/CWinDesktop.h.
#include "CWinDesktop.h"

#include <windows.h>
#include <shellscalingapi.h>
#include <wtsapi32.h>

uint32_t ds5_monitor_dpi(void *monitor) {
    UINT x = 0, y = 0;
    return SUCCEEDED(GetDpiForMonitor((HMONITOR)monitor, MDT_EFFECTIVE_DPI, &x, &y)) ? x : 0;
}

int ds5_session_locked(void) {
    WTSINFOEXW *info = NULL;
    DWORD size = 0;
    int answer = -1;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTSSessionInfoEx, (LPWSTR *)&info, &size)) return -1;
    if (info && size >= sizeof *info && info->Level == 1) {
        LONG flags = info->Data.WTSInfoExLevel1.SessionFlags;
        if (flags == WTS_SESSIONSTATE_LOCK) answer = 1;
        else if (flags == WTS_SESSIONSTATE_UNLOCK) answer = 0;
    }
    WTSFreeMemory(info);
    return answer;
}

int ds5_session_watch(void *window) {
    return WTSRegisterSessionNotification((HWND)window, NOTIFY_FOR_THIS_SESSION) ? 1 : 0;
}

// GUID_POWER_SAVING_STATUS (winnt.h), by its value so that nothing has to be linked for it.
static const GUID power_saving_status = {0xE00958C0, 0xC213, 0x4ACE, {0xAC, 0x77, 0xFE, 0xCC, 0xED, 0x2E, 0xEE, 0xA5}};

int ds5_power_watch(void *window) {
    return RegisterPowerSettingNotification((HANDLE)window, &power_saving_status, DEVICE_NOTIFY_WINDOW_HANDLE) ? 1 : 0;
}
