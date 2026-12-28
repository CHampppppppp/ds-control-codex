// See include/CWinLanguage.h.
#include <windows.h>
#include <imm.h>
#include "CWinLanguage.h"

// WM_IME_CONTROL's questions that the headers leave out. Microsoft Pinyin answers them; setting the same it ignores.
#define GET_CONVERSION 0x0001
#define GET_OPEN 0x0005

static HWND focused(GUITHREADINFO *info, HKL *layout) {
    HWND front = GetForegroundWindow();
    DWORD thread = GetWindowThreadProcessId(front, NULL);
    ZeroMemory(info, sizeof *info);
    info->cbSize = sizeof *info;
    *layout = GetKeyboardLayout(thread);
    return GetGUIThreadInfo(thread, info) && info->hwndFocus ? info->hwndFocus : front;
}
static int chinese(HKL layout) { return PRIMARYLANGID(LOWORD((DWORD_PTR)layout)) == LANG_CHINESE; }
// The other program answers, or has 100 ms.
static int ask(HWND window, WPARAM what, DWORD_PTR *answer) {
    HWND method = ImmGetDefaultIMEWnd(window);
    *answer = 0;
    return method && SendMessageTimeoutW(method, WM_IME_CONTROL, what, 0, SMTO_ABORTIFHUNG, 100, answer);
}
static int converting(HWND window) {
    DWORD_PTR open, mode;
    return ask(window, GET_CONVERSION, &mode) && ask(window, GET_OPEN, &open) && open && (mode & IME_CMODE_NATIVE);
}

int ds5_input_language(wchar_t *name, int count) {
    GUITHREADINFO info;
    HKL layout;
    HWND window = focused(&info, &layout);
    if (!GetLocaleInfoW(MAKELCID(LOWORD((DWORD_PTR)layout), SORT_DEFAULT), LOCALE_SLOCALIZEDLANGUAGENAME, name, count)) name[0] = 0;
    return !window || !chinese(layout) ? 0 : converting(window) ? 2 : 1;
}

int ds5_input_chinese(void) {
    GUITHREADINFO info;
    HKL layout, all[32];
    HWND window = focused(&info, &layout);
    int count = GetKeyboardLayoutList(32, all);
    for (int i = 0; window && i < count; i++)
        if (chinese(all[i])) return PostMessageW(window, WM_INPUTLANGCHANGEREQUEST, 0, (LPARAM)all[i]) != 0;
    return 0;
}

int ds5_caret(int32_t *left, int32_t *top, int32_t *right, int32_t *bottom) {
    GUITHREADINFO info;
    HKL layout;
    focused(&info, &layout);
    RECT rect = info.rcCaret;
    if (!info.hwndCaret || rect.bottom <= rect.top) return 0;
    MapWindowPoints(info.hwndCaret, NULL, (POINT *)&rect, 2);
    *left = rect.left; *top = rect.top; *right = rect.right; *bottom = rect.bottom;
    return 1;
}
