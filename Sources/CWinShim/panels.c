// See include/CWinPanels.h.
#define COBJMACROS
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include "CWinPanels.h"

/// Adds the item's path at the end of `*paths`, which holds `*used` characters.
static HRESULT add(IShellItem *item, uint16_t **paths, size_t *used, uint32_t *count) {
    PWSTR path = NULL;
    HRESULT result = IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path);
    if (FAILED(result)) return result;
    size_t length = (size_t)lstrlenW(path) + 1;
    uint16_t *longer = realloc(*paths, (*used + length) * sizeof(uint16_t));
    if (longer) {
        memcpy(longer + *used, path, length * sizeof(uint16_t));
        *paths = longer;
        *used += length;
        *count += 1;
    }
    CoTaskMemFree(path);
    return longer ? S_OK : E_OUTOFMEMORY;
}

uint16_t *ds5_panel(void *owner, int kind, const uint16_t *name, const uint16_t *types, const uint16_t *button, uint32_t *count) {
    IFileDialog *panel = NULL;
    uint16_t *paths = NULL;
    size_t used = 0;
    *count = 0;
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    const CLSID *class = kind == DS5_PANEL_SAVE ? &CLSID_FileSaveDialog : &CLSID_FileOpenDialog;
    if (SUCCEEDED(CoCreateInstance(class, NULL, CLSCTX_INPROC_SERVER, &IID_IFileDialog, (void **)&panel))) {
        FILEOPENDIALOGOPTIONS options = 0;
        IFileDialog_GetOptions(panel, &options);
        options |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR;
        if (kind == DS5_PANEL_OPEN_MANY) options |= FOS_ALLOWMULTISELECT;
        if (kind == DS5_PANEL_FOLDER) options |= FOS_PICKFOLDERS;
        IFileDialog_SetOptions(panel, options);
        if (types) {
            COMDLG_FILTERSPEC filter = { (LPCWSTR)types, (LPCWSTR)types };
            IFileDialog_SetFileTypes(panel, 1, &filter);
            // "*.json" alone: the name typed in the save panel gets that ending.
            if (kind == DS5_PANEL_SAVE && types[0] == L'*' && types[1] == L'.') IFileDialog_SetDefaultExtension(panel, (LPCWSTR)types + 2);
        }
        if (name) IFileDialog_SetFileName(panel, (LPCWSTR)name);
        if (button) IFileDialog_SetOkButtonLabel(panel, (LPCWSTR)button);
        if (SUCCEEDED(IFileDialog_Show(panel, owner))) {
            IFileOpenDialog *open = NULL;
            IShellItemArray *all = NULL;
            IShellItem *item = NULL;
            DWORD chosen = 0;
            if (kind == DS5_PANEL_OPEN_MANY && SUCCEEDED(IFileDialog_QueryInterface(panel, &IID_IFileOpenDialog, (void **)&open))
                && SUCCEEDED(IFileOpenDialog_GetResults(open, &all)) && SUCCEEDED(IShellItemArray_GetCount(all, &chosen))) {
                for (DWORD i = 0; i < chosen; i++) {
                    if (FAILED(IShellItemArray_GetItemAt(all, i, &item))) continue;
                    add(item, &paths, &used, count);
                    IShellItem_Release(item);
                }
            } else if (kind != DS5_PANEL_OPEN_MANY && SUCCEEDED(IFileDialog_GetResult(panel, &item))) {
                add(item, &paths, &used, count);
                IShellItem_Release(item);
            }
            if (all) IShellItemArray_Release(all);
            if (open) IFileOpenDialog_Release(open);
        }
        IFileDialog_Release(panel);
    }
    if (SUCCEEDED(com)) CoUninitialize();
    return paths;
}

void ds5_panel_free(uint16_t *paths) { free(paths); }
