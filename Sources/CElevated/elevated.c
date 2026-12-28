// XP-314: what DS Control and its helper for administrators' windows share (CElevated.h).
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <shlobj.h>
#include <wchar.h>
#include "CElevated.h"

int dse_valid(const dse_event *events, int count) {
    if (!events || count < 1 || count > DSE_MAX_EVENTS) return 0;
    for (int i = 0; i < count; i++) {
        const dse_event *e = &events[i];
        if (e->down > 1) return 0;
        switch (e->kind) {
        case 1: {
            uint16_t high = e->code >> 8;
            if ((e->code & 0xFF) == 0 || (high != 0 && high != 0xE0)) return 0;
            break;
        }
        case 2: if (e->code == 0) return 0; break;
        case 3: if (e->a < 0 || e->a > 65535 || e->b < 0 || e->b > 65535) return 0; break;
        case 4: if (e->code > 2) return 0; break;
        case 5: if (e->code > 1 || e->a < -12000 || e->a > 12000 || e->a == 0) return 0; break;
        default: return 0;
        }
    }
    return 1;
}

int dse_pipe_name(uint16_t *name, uint32_t capacity) {
    HANDLE token = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return (int)GetLastError();
    BYTE buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
    DWORD size = 0;
    BOOL got = GetTokenInformation(token, TokenUser, buffer, sizeof buffer, &size);
    CloseHandle(token);
    if (!got) return (int)GetLastError();
    LPWSTR sid = NULL;
    if (!ConvertSidToStringSidW(((TOKEN_USER *)buffer)->User.Sid, &sid)) return (int)GetLastError();
    int written = _snwprintf_s((wchar_t *)name, capacity, _TRUNCATE, L"\\\\.\\pipe\\DSControl.Elevated.%ls", sid);
    LocalFree(sid);
    return written < 0 ? ERROR_INSUFFICIENT_BUFFER : 0;
}

int dse_helper_path(uint16_t *path, uint32_t capacity) {
    PWSTR folder = NULL;
    HRESULT result = SHGetKnownFolderPath(&FOLDERID_ProgramFiles, 0, NULL, &folder);
    if (FAILED(result)) return (int)result;
    int written = _snwprintf_s((wchar_t *)path, capacity, _TRUNCATE, L"%ls\\DS Control Helper\\ds-control-elevated.exe", folder);
    CoTaskMemFree(folder);
    return written < 0 ? ERROR_INSUFFICIENT_BUFFER : 0;
}

int dse_process_path(uint32_t process, uint16_t *path, uint32_t capacity) {
    HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
    if (!handle) return (int)GetLastError();
    DWORD size = capacity;
    BOOL got = QueryFullProcessImageNameW(handle, 0, (LPWSTR)path, &size);
    CloseHandle(handle);
    return got ? 0 : (int)GetLastError();
}

uint32_t dse_integrity(uint32_t process) {
    HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process), token = NULL;
    if (!handle) return 0;
    BOOL opened = OpenProcessToken(handle, TOKEN_QUERY, &token);
    CloseHandle(handle);
    if (!opened) return 0;
    BYTE buffer[sizeof(TOKEN_MANDATORY_LABEL) + SECURITY_MAX_SID_SIZE];
    DWORD size = 0, level = 0;
    if (GetTokenInformation(token, TokenIntegrityLevel, buffer, sizeof buffer, &size)) {
        PSID sid = ((TOKEN_MANDATORY_LABEL *)buffer)->Label.Sid;
        UCHAR count = *GetSidSubAuthorityCount(sid);
        if (count > 0) level = *GetSidSubAuthority(sid, count - 1);
    }
    CloseHandle(token);
    return level;
}

void *dse_connect(void) {
    wchar_t name[256], expected[MAX_PATH], server[MAX_PATH];
    if (dse_pipe_name((uint16_t *)name, 256) || dse_helper_path((uint16_t *)expected, MAX_PATH)) return NULL;
    // SECURITY_IDENTIFICATION: the helper may ask who we are, and may not act as us.
    HANDLE pipe = CreateFileW(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING,
                              SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, NULL);
    if (pipe == INVALID_HANDLE_VALUE) return NULL;
    ULONG process = 0;
    DWORD mode = PIPE_READMODE_MESSAGE;
    // Whoever made a pipe of this name first is answering: only the installed helper is told anything.
    if (!GetNamedPipeServerProcessId(pipe, &process) || dse_process_path(process, (uint16_t *)server, MAX_PATH)
        || _wcsicmp(server, expected) != 0 || !SetNamedPipeHandleState(pipe, &mode, NULL, NULL)) {
        CloseHandle(pipe);
        return NULL;
    }
    return pipe;
}

int dse_send(void *link, const dse_event *events, int count) {
    if (!link || !dse_valid(events, count)) return 0;
    BYTE answer = 0;
    DWORD read = 0;
    if (!TransactNamedPipe((HANDLE)link, (LPVOID)events, (DWORD)(count * sizeof(dse_event)), &answer, 1, &read, NULL) || read != 1) return 0;
    return answer;
}

void dse_close(void *link) {
    if (link) CloseHandle((HANDLE)link);
}
