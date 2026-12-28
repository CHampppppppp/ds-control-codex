// The input language of the window in front, and where its text cursor is (XP-210, the floating keyboard).
#pragma once
#include <stdint.h>
#include <wchar.h>

/// The language's own name (`name`: at least 85 characters). 2 when an input method turns what is typed
/// into Chinese now, 1 when it is there and lets letters through, 0 when the language is another one.
int ds5_input_language(wchar_t *name, int count);
/// Asks the window in front to change to a Chinese input method; 0 when there is none.
int ds5_input_chinese(void);
/// The text cursor of the window in front, in pixels of the desktop; 0 when that program does not say.
int ds5_caret(int32_t *left, int32_t *top, int32_t *right, int32_t *bottom);
