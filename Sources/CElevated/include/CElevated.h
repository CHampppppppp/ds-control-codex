#ifndef CELEVATED_H
#define CELEVATED_H

#include <stdint.h>

// XP-314: controlling administrators' windows (2026-12-22, the maintainer chose it and took its risk). A program of
// its own, `ds-control-elevated.exe`, installed by an administrator under Program Files and started at logon with
// the user's full rights, sends what DS Control asks for while an administrator's window is in front, and nothing
// else: it opens no program, reads nothing, and refuses when no such window is in front.
//
// The two talk over a pipe only this user can open. The helper serves only the DS Control installed at the path
// written beside it by the installer (an administrator's folder); DS Control talks only to the helper at its place
// under Program Files. What it sends is a list of input events, checked one by one before anything is sent.

/// One input event on the pipe, 12 bytes. `kind`: 1 a key (`code` the scan code, 0xE0xx extended), 2 a UTF-16 unit
/// (`code`), 3 the pointer to a place (`a`, `b` from 0 to 65535 over the whole desktop), 4 a button (`code` 0 left,
/// 1 right, 2 middle: left is the one that clicks), 5 the wheel (`a` the amount, `code` 1 sideways). `down` 0 or 1.
typedef struct {
    uint8_t kind;
    uint8_t down;
    uint16_t code;
    int32_t a;
    int32_t b;
} dse_event;

enum { DSE_MAX_EVENTS = 64 };
/// The helper's answer, one byte.
enum { DSE_SENT = 1, DSE_NOT_ALL = 2, DSE_NOT_IN_FRONT = 3, DSE_REFUSED = 4 };
/// In `dwExtraInfo` of everything sent, as the App's own (WindowsInjector.mark).
#define DSE_MARK 0x44534354u

/// Whether every event is one the helper sends: known kinds, keys and places in range. 1 or 0.
int dse_valid(const dse_event *events, int count);

/// The pipe's name for the user running this program, into `name` (`capacity` characters with the end). 0, or an error.
int dse_pipe_name(uint16_t *name, uint32_t capacity);
/// Where the helper is installed: `%ProgramFiles%\DS Control Helper\ds-control-elevated.exe`. 0, or an error.
int dse_helper_path(uint16_t *path, uint32_t capacity);

/// The App's end. Opens the pipe when the program serving it is the installed helper; null when not.
void *dse_connect(void);
/// Sends `count` events and waits for the answer (`DSE_…`); 0 when the pipe is gone (close it then).
int dse_send(void *link, const dse_event *events, int count);
void dse_close(void *link);

/// The full path of a process's program into `path`. 0, or an error.
int dse_process_path(uint32_t process, uint16_t *path, uint32_t capacity);
/// The integrity level a process runs at (0x2000 an ordinary program, 0x3000 an administrator's); 0 when unknown.
uint32_t dse_integrity(uint32_t process);

#endif
