// See include/CWinApps.h.
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <appmodel.h>
#include <dwmapi.h>
#include <propkey.h>
#include <propsys.h>
#include <shellapi.h>
#include <shlguid.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>
#include "CWinApps.h"

static int com(void) { return SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE)); }

static void copy(uint16_t *to, const wchar_t *from) { lstrcpynW((wchar_t *)to, from ? from : L"", DS5_APP_TEXT); }

static int is_class(HWND window, const wchar_t *name) {
    wchar_t class[128];
    return GetClassNameW(window, class, 128) && lstrcmpW(class, name) == 0;
}

static BOOL CALLBACK core(HWND child, LPARAM found) {
    if (!is_class(child, L"Windows.UI.Core.CoreWindow")) return TRUE;
    *(HWND *)found = child;
    return FALSE;
}

int ds5_window_app(void *window, ds5_app *app) {
    ZeroMemory(app, sizeof *app);
    app->settled = 1;
    HWND inner = NULL;
    if (is_class((HWND)window, L"ApplicationFrameWindow")) {
        EnumChildWindows((HWND)window, core, (LPARAM)&inner);
        app->settled = inner != NULL;
    }
    DWORD process = 0;
    if (!GetWindowThreadProcessId(inner ? inner : (HWND)window, &process)) return 0;
    app->process = process;
    HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
    if (handle) {
        DWORD length = DS5_APP_TEXT;
        if (!QueryFullProcessImageNameW(handle, 0, (wchar_t *)app->program, &length)) app->program[0] = 0;
        UINT32 room = DS5_APP_TEXT;
        if (GetApplicationUserModelId(handle, &room, (wchar_t *)app->package_id) != ERROR_SUCCESS) app->package_id[0] = 0;
        FILETIME made, ended, kernel, user;
        if (GetProcessTimes(handle, &made, &ended, &kernel, &user)) app->started = ((uint64_t)made.dwHighDateTime << 32) | made.dwLowDateTime;
        CloseHandle(handle);
    }
    int inited = com();
    IPropertyStore *store = NULL;
    if (SUCCEEDED(SHGetPropertyStoreForWindow((HWND)window, &IID_IPropertyStore, (void **)&store))) {
        PROPVARIANT value;
        PropVariantInit(&value);
        if (SUCCEEDED(IPropertyStore_GetValue(store, &PKEY_AppUserModel_ID, &value)) && value.vt == VT_LPWSTR) copy(app->window_id, value.pwszVal);
        PropVariantClear(&value);
        IPropertyStore_Release(store);
    }
    if (inited) CoUninitialize();
    return 1;
}

int ds5_window_is_switcher(void *opaque) {
    HWND window = (HWND)opaque;
    return is_class(window, L"XamlExplorerHostIslandWindow") || is_class(window, L"MultitaskingViewFrame")
        || is_class(window, L"ForegroundStaging") || is_class(window, L"TaskSwitcherWnd");
}

static int cloaked(HWND window) {
    DWORD value = 0;
    return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &value, sizeof value)) && value;
}

int ds5_window_listed(void *opaque) {
    HWND window = (HWND)opaque;
    if (!IsWindowVisible(window)) return 0;
    LONG_PTR style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    if (!(style & WS_EX_APPWINDOW)) {
        if (style & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) return 0;
        if (GetWindow(window, GW_OWNER)) return 0;
    }
    if (GetWindowTextLengthW(window) == 0 || is_class(window, L"Progman")) return 0;
    return !cloaked(window);
}

static int drawn_at(HWND window, RECT *at) {
    return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, at, sizeof *at)) || GetWindowRect(window, at);
}
static BOOL CALLBACK add_screen(HMONITOR monitor, HDC dc, LPRECT at, LPARAM all) {
    (void)monitor; (void)dc;
    HRGN one = CreateRectRgnIndirect(at);
    CombineRgn((HRGN)all, (HRGN)all, one, RGN_OR);
    DeleteObject(one);
    return TRUE;
}

int ds5_window_seen(void *opaque) {
    HWND window = (HWND)opaque;
    RECT at;
    if (!IsWindowVisible(window) || IsIconic(window) || cloaked(window)) return 0;
    if (!drawn_at(window, &at)) return 1;
    HRGN left = CreateRectRgn(0, 0, 0, 0), one = CreateRectRgnIndirect(&at), shape = CreateRectRgn(0, 0, 0, 0);
    EnumDisplayMonitors(NULL, NULL, add_screen, (LPARAM)left);
    int kind = CombineRgn(left, left, one, RGN_AND), most = 2000;
    // The order may change on the way; the next look is half a second later.
    for (HWND above = GetWindow(window, GW_HWNDPREV); above && kind != NULLREGION && most--; above = GetWindow(above, GW_HWNDPREV)) {
        if (!IsWindowVisible(above) || IsIconic(above) || cloaked(above)) continue;
        if (GetWindowLongPtrW(above, GWL_EXSTYLE) & (WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOREDIRECTIONBITMAP)) continue;
        if (GetWindowRgn(above, shape) != ERROR || !drawn_at(above, &at)) continue;
        SetRectRgn(one, at.left, at.top, at.right, at.bottom);
        kind = CombineRgn(left, left, one, RGN_DIFF);
    }
    DeleteObject(left); DeleteObject(one); DeleteObject(shape);
    return kind != NULLREGION;
}

int ds5_apps_installed(ds5_app_found found, void *context) {
    int inited = com(), count = 0;
    IShellItem *folder = NULL;
    IEnumShellItems *items = NULL;
    if (SUCCEEDED(SHCreateItemFromParsingName(L"shell:AppsFolder", NULL, &IID_IShellItem, (void **)&folder))
        && SUCCEEDED(IShellItem_BindToHandler(folder, NULL, &BHID_EnumItems, &IID_IEnumShellItems, (void **)&items))) {
        IShellItem *item = NULL;
        while (IEnumShellItems_Next(items, 1, &item, NULL) == S_OK) {
            IShellItem2 *more = NULL;
            LPWSTR id = NULL, name = NULL, target = NULL;
            if (SUCCEEDED(IShellItem_QueryInterface(item, &IID_IShellItem2, (void **)&more))) {
                IShellItem2_GetString(more, &PKEY_AppUserModel_ID, &id);
                IShellItem2_GetString(more, &PKEY_Link_TargetParsingPath, &target);
                IShellItem2_Release(more);
            }
            IShellItem_GetDisplayName(item, SIGDN_NORMALDISPLAY, &name);
            if (id && name) { found(context, (uint16_t *)id, (uint16_t *)name, (uint16_t *)(target ? target : L"")); count++; }
            CoTaskMemFree(id); CoTaskMemFree(name); CoTaskMemFree(target);
            IShellItem_Release(item);
        }
    }
    if (items) IEnumShellItems_Release(items);
    if (folder) IShellItem_Release(folder);
    if (inited) CoUninitialize();
    return count;
}

int ds5_item_name(const uint16_t *path, uint16_t *name) {
    int inited = com(), done = 0;
    IShellItem2 *item = NULL;
    name[0] = 0;
    if (SUCCEEDED(SHCreateItemFromParsingName((const wchar_t *)path, NULL, &IID_IShellItem2, (void **)&item))) {
        LPWSTR text = NULL;
        // A program's file says its product's name in its description; its file name is the last resort.
        if (FAILED(IShellItem2_GetString(item, &PKEY_FileDescription, &text)) || !text || !*text) {
            CoTaskMemFree(text);
            text = NULL;
            IShellItem2_GetDisplayName(item, SIGDN_NORMALDISPLAY, &text);
        }
        if (text && *text) { copy(name, text); done = 1; }
        CoTaskMemFree(text);
        IShellItem2_Release(item);
    }
    if (inited) CoUninitialize();
    return done;
}

static uint32_t png(HBITMAP bitmap, uint8_t *bytes, uint32_t room) {
    uint32_t length = 0;
    IWICImagingFactory *factory = NULL;
    IWICBitmap *picture = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *frame = NULL;
    IStream *stream = NULL;
    if (SUCCEEDED(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &IID_IWICImagingFactory, (void **)&factory))
        && SUCCEEDED(IWICImagingFactory_CreateBitmapFromHBITMAP(factory, bitmap, NULL, WICBitmapUsePremultipliedAlpha, &picture))
        && SUCCEEDED(CreateStreamOnHGlobal(NULL, TRUE, &stream))
        && SUCCEEDED(IWICImagingFactory_CreateEncoder(factory, &GUID_ContainerFormatPng, NULL, &encoder))
        && SUCCEEDED(IWICBitmapEncoder_Initialize(encoder, stream, WICBitmapEncoderNoCache))
        && SUCCEEDED(IWICBitmapEncoder_CreateNewFrame(encoder, &frame, NULL))
        && SUCCEEDED(IWICBitmapFrameEncode_Initialize(frame, NULL))
        && SUCCEEDED(IWICBitmapFrameEncode_WriteSource(frame, (IWICBitmapSource *)picture, NULL))
        && SUCCEEDED(IWICBitmapFrameEncode_Commit(frame)) && SUCCEEDED(IWICBitmapEncoder_Commit(encoder))) {
        STATSTG stat;
        HGLOBAL memory = NULL;
        if (SUCCEEDED(IStream_Stat(stream, &stat, STATFLAG_NONAME)) && SUCCEEDED(GetHGlobalFromStream(stream, &memory))) {
            length = stat.cbSize.LowPart;
            void *data = length <= room ? GlobalLock(memory) : NULL;
            if (data) { CopyMemory(bytes, data, length); GlobalUnlock(memory); }
        }
    }
    if (frame) IWICBitmapFrameEncode_Release(frame);
    if (encoder) IWICBitmapEncoder_Release(encoder);
    if (stream) IStream_Release(stream);
    if (picture) IWICBitmap_Release(picture);
    if (factory) IWICImagingFactory_Release(factory);
    return length;
}

uint32_t ds5_item_icon(const uint16_t *path, int size, uint8_t *bytes, uint32_t room) {
    int inited = com();
    uint32_t length = 0;
    IShellItemImageFactory *images = NULL;
    if (SUCCEEDED(SHCreateItemFromParsingName((const wchar_t *)path, NULL, &IID_IShellItemImageFactory, (void **)&images))) {
        HBITMAP bitmap = NULL;
        SIZE wanted = { size, size };
        if (SUCCEEDED(IShellItemImageFactory_GetImage(images, wanted, SIIGBF_ICONONLY | SIIGBF_BIGGERSIZEOK, &bitmap))) {
            length = png(bitmap, bytes, room);
            DeleteObject(bitmap);
        }
        IShellItemImageFactory_Release(images);
    }
    if (inited) CoUninitialize();
    return length;
}

// Only the program that had the last input may change what is in front. An input that does nothing makes that us.
static void last_input(void) {
    INPUT nothing;
    ZeroMemory(&nothing, sizeof nothing);
    nothing.type = INPUT_MOUSE;
    SendInput(1, &nothing, sizeof nothing);
}

static int open_item(const uint16_t *item, int show, HANDLE *process) {
    int inited = com();
    // And we hand it on, or a new window would open behind the one in front.
    last_input();
    AllowSetForegroundWindow(ASFW_ANY);
    SHELLEXECUTEINFOW info = { sizeof info };
    info.fMask = SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC | (process ? SEE_MASK_NOCLOSEPROCESS : 0);
    info.lpFile = (const wchar_t *)item;
    info.nShow = show;
    int done = ShellExecuteExW(&info);
    if (process) *process = info.hProcess;
    if (inited) CoUninitialize();
    return done;
}

int ds5_item_open(const uint16_t *item) { return open_item(item, SW_SHOWNORMAL, NULL); }

static BOOL CALLBACK show_console(HWND window, LPARAM owner) {
    DWORD process = 0;
    wchar_t name[32];
    // A console's window says it belongs to the program that runs in it.
    GetWindowThreadProcessId(window, &process);
    if (process != (DWORD)owner || !GetClassNameW(window, name, 32) || lstrcmpW(name, L"ConsoleWindowClass")) return TRUE;
    ShowWindowAsync(window, SW_SHOWNORMAL);
    SetForegroundWindow(window);
    return FALSE;
}

int ds5_script_run(const uint16_t *script, uint32_t patience) {
    HWND before = GetForegroundWindow();
    HANDLE process = NULL;
    if (!open_item(script, SW_HIDE, &process)) return 0;
    if (!process) return 1;
    int done = 1;
    if (WaitForSingleObject(process, patience) == WAIT_TIMEOUT) {
        if (GetForegroundWindow() == before) EnumWindows(show_console, (LPARAM)GetProcessId(process));
    } else {
        DWORD code = 0;
        GetExitCodeProcess(process, &code);
        // The code alone says little: Explorer, asked to start an application, answers 1 when it did. Its window takes a moment.
        for (int i = 0; code && i < 30 && GetForegroundWindow() == before; i++) Sleep(100);
        done = !code || GetForegroundWindow() != before;
    }
    CloseHandle(process);
    return done;
}

int ds5_window_front(void *opaque) {
    HWND window = (HWND)opaque;
    if (IsIconic(window)) ShowWindowAsync(window, SW_RESTORE);
    if (GetForegroundWindow() == window) return 1;
    last_input();
    SetForegroundWindow(window);
    for (int i = 0; i < 20; i++) {
        if (GetForegroundWindow() == window) return 1;
        Sleep(5);
    }
    return 0;
}
