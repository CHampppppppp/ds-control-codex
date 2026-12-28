// See include/CWinDoubao.h. From the XP-007 prototype (branch xplat/spike-e-inject).
#include <windows.h>
#include "CWinDoubao.h"

typedef int (__cdecl *doubao_message)(const char *endpoint, int message, int wp, int lp);
static HMODULE doubao_library;
static doubao_message doubao_send;
static const char *const doubao_endpoint = "\\\\.\\pipe\\ObricIme\\oime-server";

int32_t ds5_doubao_open(const unsigned short *library, uint32_t *error) {
    if (error) *error = 0;
    if (doubao_send) return 1;
    // Its own folder for what it depends on, then the system's: nothing from this program's folder or the PATH.
    if (!doubao_library) doubao_library = LoadLibraryExW((LPCWSTR)library, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!doubao_library) { if (error) *error = GetLastError(); return 0; }
    doubao_send = (doubao_message)(void *)GetProcAddress(doubao_library, "RpcPipe_SimpleMessage");
    if (!doubao_send) { if (error) *error = ERROR_PROC_NOT_FOUND; return 0; }
    return 1;
}

int32_t ds5_doubao_send(int32_t message, int32_t wp, int32_t lp) {
    return doubao_send ? doubao_send(doubao_endpoint, message, wp, lp) : -1;
}
