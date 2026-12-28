// Screens and the session, for Swift (XP-205): calls whose headers are outside the WinSDK module.
#ifndef CWINDESKTOP_H
#define CWINDESKTOP_H

#include <stdint.h>

/// GetDpiForMonitor (effective) of an HMONITOR; 0 when the system did not answer.
uint32_t ds5_monitor_dpi(void *monitor);
/// Whether this process's session is locked now (WTSSessionInfoEx): 1 locked, 0 not, -1 when the system did not say.
int ds5_session_locked(void);
/// WTSRegisterSessionNotification for this session: the window gets WM_WTSSESSION_CHANGE. 0 on failure.
int ds5_session_watch(void *window);
/// RegisterPowerSettingNotification for battery saver: the window gets WM_POWERBROADCAST with PBT_POWERSETTINGCHANGE, now and
/// at each change, for as long as it lives. 0 on failure.
int ds5_power_watch(void *window);

#endif
