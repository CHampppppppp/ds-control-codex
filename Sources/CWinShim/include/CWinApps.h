// Applications and their windows, for Swift (XP-206): the shell's COM interfaces, which Swift cannot call. Every call
// sets up COM for itself and may be made on any thread; all but ds5_window_app may take long enough to be felt.
#ifndef CWINAPPS_H
#define CWINAPPS_H

#include <stdint.h>

#define DS5_APP_TEXT 1024

typedef struct {
    uint32_t process;               // of the application itself, not of the frame around a packaged one
    int32_t settled;                // 0: the frame of a packaged application whose own window is not in it yet
    uint64_t started;               // the process's creation time (FILETIME); 0 when the system did not say
    uint16_t window_id[DS5_APP_TEXT];     // the AppUserModelID set on the window; empty for none
    uint16_t package_id[DS5_APP_TEXT];    // the packaged application's; empty for none
    uint16_t program[DS5_APP_TEXT];       // the program's full path
} ds5_app;
/// Whose window it is. 0 when it is gone.
int ds5_window_app(void *window, ds5_app *app);
/// The system's application switcher, which is in front while it is open.
int ds5_window_is_switcher(void *window);
/// Whether the switcher would list it: visible, not a tool window, not hidden by the shell (another desktop, a
/// suspended application).
int ds5_window_listed(void *window);

// Whether any of the window can be seen: not minimized, not on another virtual desktop, and not covered whole by the windows
// above it. A window that may be seen through (layered, composed, cut to a shape) counts as covering nothing.
int ds5_window_seen(void *window);

/// Every entry of the Start menu's list of applications. `target`: the program its shortcut starts, empty for none.
typedef void (*ds5_app_found)(void *context, const uint16_t *id, const uint16_t *name, const uint16_t *target);
int ds5_apps_installed(ds5_app_found found, void *context);
/// `item`: a shell name ("shell:AppsFolder\<id>") or a path. The display name, into DS5_APP_TEXT units. 0 for none.
int ds5_item_name(const uint16_t *item, uint16_t *name);
/// The item's icon as PNG, `size` pixels square, into `bytes`; how long it is (nothing is written when it does not fit). 0 for none.
uint32_t ds5_item_icon(const uint16_t *item, int size, uint8_t *bytes, uint32_t room);
/// Opens it the way a double-click would. 0 when the system refused.
int ds5_item_open(const uint16_t *item);
/// Runs a script without its console window, and waits until it ends or `patience` milliseconds are over. One that is still running
/// by then with nothing new in front is asking or telling something: its window is shown. One that failed: 0 when nothing new came
/// to the front, so that the caller says so.
int ds5_script_run(const uint16_t *script, uint32_t patience);

/// Brings a window to the front, restoring a minimized one. 0 when the system refused.
int ds5_window_front(void *window);

#endif
