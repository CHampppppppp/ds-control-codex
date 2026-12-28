// XP-314: the helper for administrators' windows (CElevated.h says what it is for). Started at logon by a scheduled
// task with the user's full rights; one instance a user. It serves one DS Control at a time: the one installed at the
// path in `allowed.txt` beside it, in this user's session. While an administrator's window is in front it sends what
// it is asked, as SendInput; it lets go of what it pressed when DS Control goes. It opens no program and reads nothing.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <wchar.h>
#include "CElevated.h"

static wchar_t allowed[MAX_PATH];
// What went down through here and has not come up: let go when the App goes.
static uint16_t keys[32]; static int keyCount;
static uint8_t buttons[3];

static int read_allowed(void) {
    wchar_t own[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, own, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) return 0;
    wchar_t *slash = wcsrchr(own, L'\\');
    if (!slash) return 0;
    wcscpy_s(slash + 1, MAX_PATH - (slash + 1 - own), L"allowed.txt");
    HANDLE file = CreateFileW(own, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return 0;
    char text[MAX_PATH * 3] = {0};
    DWORD read = 0;
    BOOL ok = ReadFile(file, text, sizeof text - 1, &read, NULL);
    CloseHandle(file);
    if (!ok) return 0;
    while (read > 0 && (text[read - 1] == '\r' || text[read - 1] == '\n' || text[read - 1] == ' ')) text[--read] = 0;
    int start = read >= 3 && (unsigned char)text[0] == 0xEF ? 3 : 0;     // a UTF-8 mark
    return MultiByteToWideChar(CP_UTF8, 0, text + start, -1, allowed, MAX_PATH) > 1;
}

static int trusted(HANDLE pipe) {
    ULONG process = 0;
    DWORD theirs = 0, ours = 0;
    wchar_t path[MAX_PATH];
    if (!GetNamedPipeClientProcessId(pipe, &process)) return 0;
    if (!ProcessIdToSessionId(process, &theirs) || !ProcessIdToSessionId(GetCurrentProcessId(), &ours) || theirs != ours) return 0;
    return dse_process_path(process, (uint16_t *)path, MAX_PATH) == 0 && _wcsicmp(path, allowed) == 0;
}

static int administrator_in_front(void) {
    HWND window = GetForegroundWindow();
    DWORD process = 0;
    if (!window || !GetWindowThreadProcessId(window, &process)) return 0;
    return dse_integrity(process) >= 0x3000;
}

static void remember(const dse_event *e) {
    if (e->kind == 1) {
        for (int i = 0; i < keyCount; i++) if (keys[i] == e->code) { keys[i] = keys[--keyCount]; break; }
        if (e->down && keyCount < 32) keys[keyCount++] = e->code;
    } else if (e->kind == 4) buttons[e->code] = e->down;
}

static INPUT input(const dse_event *e) {
    INPUT in = {0};
    int swapped = GetSystemMetrics(SM_SWAPBUTTON) != 0;
    if (e->kind == 1 || e->kind == 2) {
        in.type = INPUT_KEYBOARD;
        in.ki.dwExtraInfo = DSE_MARK;
        if (e->kind == 1) {
            in.ki.wScan = e->code & 0xFF;
            in.ki.dwFlags = KEYEVENTF_SCANCODE | ((e->code >> 8) == 0xE0 ? KEYEVENTF_EXTENDEDKEY : 0);
        } else {
            in.ki.wScan = e->code;
            in.ki.dwFlags = KEYEVENTF_UNICODE;
        }
        if (!e->down) in.ki.dwFlags |= KEYEVENTF_KEYUP;
        return in;
    }
    in.type = INPUT_MOUSE;
    in.mi.dwExtraInfo = DSE_MARK;
    switch (e->kind) {
    case 3: in.mi.dx = e->a; in.mi.dy = e->b; in.mi.dwFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK; break;
    case 5: in.mi.mouseData = (DWORD)e->a; in.mi.dwFlags = e->code ? MOUSEEVENTF_HWHEEL : MOUSEEVENTF_WHEEL; break;
    case 4:
        if (e->code == 2) in.mi.dwFlags = e->down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP;
        else if ((e->code == 0) != swapped) in.mi.dwFlags = e->down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
        else in.mi.dwFlags = e->down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP;
        break;
    }
    return in;
}

static void let_go(void) {
    INPUT ins[40]; int n = 0;
    for (int i = keyCount - 1; i >= 0; i--) { dse_event e = {1, 0, keys[i], 0, 0}; ins[n++] = input(&e); }
    for (uint16_t b = 0; b < 3; b++) if (buttons[b]) { dse_event e = {4, 0, b, 0, 0}; ins[n++] = input(&e); }
    if (n) SendInput((UINT)n, ins, sizeof(INPUT));
    keyCount = 0; buttons[0] = buttons[1] = buttons[2] = 0;
}

static BYTE serve(const dse_event *events, int count) {
    if (!dse_valid(events, count)) return DSE_REFUSED;
    if (!administrator_in_front()) return DSE_NOT_IN_FRONT;
    INPUT ins[DSE_MAX_EVENTS];
    for (int i = 0; i < count; i++) ins[i] = input(&events[i]);
    UINT sent = SendInput((UINT)count, ins, sizeof(INPUT));
    for (UINT i = 0; i < sent; i++) remember(&events[i]);
    return sent == (UINT)count ? DSE_SENT : DSE_NOT_ALL;
}

static HANDLE open_pipe(const wchar_t *name, int first) {
    // This user and the system only; an ordinary program of this user may write to it (the label).
    HANDLE token = NULL;
    BYTE buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
    DWORD size = 0;
    LPWSTR sid = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return INVALID_HANDLE_VALUE;
    BOOL got = GetTokenInformation(token, TokenUser, buffer, sizeof buffer, &size);
    CloseHandle(token);
    if (!got || !ConvertSidToStringSidW(((TOKEN_USER *)buffer)->User.Sid, &sid)) return INVALID_HANDLE_VALUE;
    wchar_t sddl[256];
    _snwprintf_s(sddl, 256, _TRUNCATE, L"D:P(A;;GRGW;;;%ls)(A;;GA;;;SY)S:(ML;;NW;;;ME)", sid);
    LocalFree(sid);
    SECURITY_ATTRIBUTES attributes = {sizeof attributes, NULL, FALSE};
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, SDDL_REVISION_1, &attributes.lpSecurityDescriptor, NULL))
        return INVALID_HANDLE_VALUE;
    HANDLE pipe = CreateNamedPipeW(name, PIPE_ACCESS_DUPLEX | (first ? FILE_FLAG_FIRST_PIPE_INSTANCE : 0),
                                   PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
                                   1, 16, sizeof(dse_event) * DSE_MAX_EVENTS, 0, &attributes);
    LocalFree(attributes.lpSecurityDescriptor);
    return pipe;
}

int main(void) {
    wchar_t name[256];
    if (!read_allowed() || dse_pipe_name((uint16_t *)name, 256)) return 2;
    // One a user: a second one, or a program that took the name first, ends this one.
    HANDLE pipe = open_pipe(name, 1);
    if (pipe == INVALID_HANDLE_VALUE) return 3;
    for (;;) {
        if (!ConnectNamedPipe(pipe, NULL) && GetLastError() != ERROR_PIPE_CONNECTED) { Sleep(100); continue; }
        if (trusted(pipe)) {
            dse_event events[DSE_MAX_EVENTS + 1];
            for (;;) {
                DWORD read = 0;
                if (!ReadFile(pipe, events, sizeof events, &read, NULL) || read == 0 || read % sizeof(dse_event) != 0) break;
                BYTE answer = serve(events, (int)(read / sizeof(dse_event)));
                DWORD wrote = 0;
                if (!WriteFile(pipe, &answer, 1, &wrote, NULL)) break;
            }
            let_go();
        }
        DisconnectNamedPipe(pipe);
    }
}
