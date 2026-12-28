// See include/CWinShim.h.
#include "CWinShim.h"

#include <windows.h>
#include <avrt.h>

void *ds5_mmcss_join(const wchar_t *task, uint32_t *error) {
    DWORD index = 0;
    HANDLE handle = AvSetMmThreadCharacteristicsW(task, &index);
    if (error) { *error = handle ? 0 : GetLastError(); }
    return handle;
}

int ds5_mmcss_leave(void *handle) {
    return AvRevertMmThreadCharacteristics((HANDLE)handle) ? 1 : 0;
}
