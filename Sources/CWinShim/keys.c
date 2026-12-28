// See include/CWinKeys.h.
#include "CWinKeys.h"

#include <windows.h>

#define MOST 32

typedef struct {
    volatile LONG64 beat;
    volatile LONG held[MOST];       // 0: free
} keys_t;

void *ds5_keys_open(const uint16_t *name) {
    // The handle stays open for as long as the process runs: the memory must be there until the very end.
    HANDLE memory = CreateFileMappingW(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, sizeof(keys_t), (const wchar_t *)name);
    if (!memory) return NULL;
    void *view = MapViewOfFile(memory, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, sizeof(keys_t));
    if (!view) CloseHandle(memory);
    return view;
}

int ds5_keys_hold(void *opaque, ds5_held held) {
    keys_t *keys = opaque;
    int empty = -1;
    for (int i = 0; i < MOST; i++) {
        if (keys->held[i] == (LONG)held) return 1;
        if (keys->held[i] == 0 && empty < 0) empty = i;
    }
    if (empty < 0) return 0;
    InterlockedIncrement64(&keys->beat);        // before the entry: a watchdog that sees it counts from now
    InterlockedExchange(&keys->held[empty], (LONG)held);
    return 1;
}

void ds5_keys_settle(void *opaque, ds5_held held) {
    keys_t *keys = opaque;
    for (int i = 0; i < MOST; i++) InterlockedCompareExchange(&keys->held[i], 0, (LONG)held);
}

int ds5_keys_count(const void *opaque) {
    const keys_t *keys = opaque;
    int count = 0;
    for (int i = 0; i < MOST; i++) count += keys->held[i] != 0;
    return count;
}

void ds5_keys_beat(void *opaque) { InterlockedIncrement64(&((keys_t *)opaque)->beat); }

int ds5_keys_release(void *opaque, uint64_t mark, int forget) {
    keys_t *keys = opaque;
    INPUT inputs[MOST];
    UINT count = 0;
    ZeroMemory(inputs, sizeof inputs);
    // The other way round than they went down, as far as the places tell: a modifier usually went first.
    for (int i = MOST - 1; i >= 0; i--) {
        LONG held = forget ? InterlockedExchange(&keys->held[i], 0) : keys->held[i];
        if (held == 0) continue;
        INPUT *input = &inputs[count++];
        if ((held >> 16) == 1) {
            input->type = INPUT_KEYBOARD;
            input->ki.wScan = (WORD)(held & 0xFF);
            input->ki.dwFlags = KEYEVENTF_SCANCODE | KEYEVENTF_KEYUP | (((held >> 8) & 0xFF) == 0xE0 ? KEYEVENTF_EXTENDEDKEY : 0);
            input->ki.dwExtraInfo = (ULONG_PTR)mark;
        } else {
            LONG button = held & 0xFFFF;
            input->type = INPUT_MOUSE;
            input->mi.dwFlags = button == 0 ? MOUSEEVENTF_LEFTUP : button == 1 ? MOUSEEVENTF_RIGHTUP : MOUSEEVENTF_MIDDLEUP;
            input->mi.dwExtraInfo = (ULONG_PTR)mark;
        }
    }
    return count ? (int)SendInput(count, inputs, sizeof(INPUT)) : 0;
}

static keys_t *crashing;
static uint64_t crash_mark;

static LONG CALLBACK crashed(EXCEPTION_POINTERS *pointers) {
    switch (pointers->ExceptionRecord->ExceptionCode) {
    case EXCEPTION_ACCESS_VIOLATION: case EXCEPTION_ILLEGAL_INSTRUCTION: case EXCEPTION_INT_DIVIDE_BY_ZERO:
    case EXCEPTION_STACK_OVERFLOW: case 0xC0000409:                                    // fail-fast
        if (ds5_keys_count(crashing) > 0) ds5_keys_release(crashing, crash_mark, 1);
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

void ds5_keys_release_on_crash(void *keys, uint64_t mark) {
    if (crashing) return;
    crash_mark = mark;
    crashing = keys;
    AddVectoredExceptionHandler(1, crashed);
}

int ds5_keys_watch(void *opaque, uint32_t process, uint32_t stale_ms, uint64_t mark) {
    keys_t *keys = opaque;
    HANDLE watched = OpenProcess(SYNCHRONIZE, FALSE, process);
    if (!watched) { ds5_keys_release(keys, mark, 1); return 1; }
    LONG64 last = keys->beat;
    ULONGLONG still = 0;                // since when: the clock of the first look at something held and not beating
    int released = 0;
    // Idle, it looks four times a second; a key held for less than that is let go by the process's end anyway.
    while (WaitForSingleObject(watched, ds5_keys_count(keys) > 0 ? 20 : 250) == WAIT_TIMEOUT) {
        LONG64 beat = keys->beat;
        ULONGLONG now = GetTickCount64();
        if (beat != last || ds5_keys_count(keys) == 0) { last = beat; still = now; released = 0; continue; }
        if (still == 0) still = now;
        // The entries stay: they are the engine's, and it may only have been late.
        if (!released && now - still > stale_ms) { ds5_keys_release(keys, mark, 0); released = 1; }
    }
    ds5_keys_release(keys, mark, 1);
    CloseHandle(watched);
    return 0;
}
