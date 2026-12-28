// What a crash leaves for the next start (XP-208).
#pragma once
#include <wchar.h>

/// When the program dies of an exception, appends "signal 0x<code> +0x<place in the program>" to the file, which exists;
/// then the system's own reporting goes on as it would. Returns 0, or the system's error.
int ds5_crash_note(const wchar_t *path);
/// Swift's print goes to `sink`, in pieces, on a thread of its own; also in a program without a console. Returns 0, or
/// -1 when it could not be arranged.
int ds5_take_output(void (*sink)(void *context, const void *bytes, int count), void *context);
