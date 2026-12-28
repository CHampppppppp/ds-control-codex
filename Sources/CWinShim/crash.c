// See include/CWinCrash.h.
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include "CWinCrash.h"

static HANDLE note = INVALID_HANDLE_VALUE;
static LPTOP_LEVEL_EXCEPTION_FILTER before;

// Nothing here asks for memory or a lock: the program may have died holding either.
static char *hex(char *at, unsigned long long value) {
    int digits = 1;
    while (digits < 16 && value >> (digits * 4)) digits++;
    *at++ = '0'; *at++ = 'x';
    while (digits--) *at++ = "0123456789ABCDEF"[value >> (digits * 4) & 15];
    return at;
}
static LONG WINAPI died(EXCEPTION_POINTERS *what) {
    char line[64] = "signal ", *at = line + 7;
    DWORD written;
    at = hex(at, what->ExceptionRecord->ExceptionCode);
    *at++ = ' '; *at++ = '+';
    at = hex(at, (unsigned long long)((char *)what->ExceptionRecord->ExceptionAddress - (char *)GetModuleHandleW(NULL)));
    *at++ = '\n';
    WriteFile(note, line, (DWORD)(at - line), &written, NULL);
    return before ? before(what) : EXCEPTION_CONTINUE_SEARCH;
}
int ds5_crash_note(const wchar_t *path) {
    note = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (note == INVALID_HANDLE_VALUE) return (int)GetLastError();
    before = SetUnhandledExceptionFilter(died);
    return 0;
}

static struct { int from; void (*sink)(void *, const void *, int); void *context; } output;
static DWORD WINAPI drain(void *unused) {
    (void)unused;
    char bytes[4096];
    int count;
    while ((count = _read(output.from, bytes, sizeof bytes)) > 0) output.sink(output.context, bytes, count);
    return 0;
}
int ds5_take_output(void (*sink)(void *, const void *, int), void *context) {
    int ends[2];
    FILE *file;
    if (_pipe(ends, 65536, _O_BINARY | _O_NOINHERIT)) return -1;
    // Without a console the streams have no file at all: they get one, and then ours in its place.
    if (freopen_s(&file, "NUL", "w", stdout) || freopen_s(&file, "NUL", "w", stderr)) return -1;
    if (_dup2(ends[1], _fileno(stdout)) || _dup2(ends[1], _fileno(stderr))) return -1;
    _close(ends[1]);
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    output.from = ends[0]; output.sink = sink; output.context = context;
    HANDLE thread = CreateThread(NULL, 0, drain, NULL, 0, NULL);
    if (!thread) return -1;
    CloseHandle(thread);
    return 0;
}
