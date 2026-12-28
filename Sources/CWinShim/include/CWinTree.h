// UI Automation (XP-305): the interface tree of other programs' windows. COM, so C (design.md §11). Every call on one
// thread, which opened it; text is good only during the call that hands it over. 0 is success, else an HRESULT.
#pragma once
#include <stdint.h>
#include <wchar.h>

enum {
    DS5_TREE_ENABLED = 1 << 0, DS5_TREE_FOCUSED = 1 << 1, DS5_TREE_FOCUSABLE = 1 << 2, DS5_TREE_PASSWORD = 1 << 3,
    DS5_TREE_INVOKE = 1 << 4, DS5_TREE_TOGGLE = 1 << 5, DS5_TREE_SELECTABLE = 1 << 6, DS5_TREE_EXPAND = 1 << 7,
    DS5_TREE_VALUE = 1 << 8, DS5_TREE_RANGE = 1 << 9, DS5_TREE_READ_ONLY = 1 << 10, DS5_TREE_SELECTED = 1 << 11,
    DS5_TREE_SCROLL_V = 1 << 12, DS5_TREE_SCROLL_H = 1 << 13, DS5_TREE_DIALOG = 1 << 14, DS5_TREE_HEADING = 1 << 15,
    DS5_TREE_TEXT = 1 << 16,
};
typedef struct {
    int32_t type;                       // UIA_…ControlTypeId
    int32_t left, top, right, bottom;   // pixels of the desktop
    uint32_t flags;
    int32_t toggle;                     // 0 off, 1 on, 2 in between
    int32_t process;
    double range, scroll_v, scroll_h;   // the scrolls in percent
    const int32_t *id; int32_t id_count;
    const wchar_t *name, *value, *help, *automation_id;
} ds5_tree_node;
/// One element at a time, a parent before its children. `element` belongs to the receiver (`ds5_tree_release`).
typedef void (*ds5_tree_visitor)(void *context, void *element, int32_t depth, const ds5_tree_node *node);

int32_t ds5_tree_open(void **tree);
void ds5_tree_close(void *tree);
int32_t ds5_tree_timeouts(void *tree, uint32_t connection, uint32_t transaction);
/// A window, or an element again: it and everything on screen below it, in one round trip.
int32_t ds5_tree_read_window(void *tree, void *window, ds5_tree_visitor visit, void *context);
int32_t ds5_tree_read_element(void *tree, void *element, ds5_tree_visitor visit, void *context);
/// One element alone: the one at a point (pixels), the one with the keyboard, the one above another. No call when
/// there is none.
int32_t ds5_tree_at(void *tree, int32_t x, int32_t y, ds5_tree_visitor visit, void *context);
int32_t ds5_tree_focused(void *tree, ds5_tree_visitor visit, void *context);
/// Where the text cursor of the focused element is (x, y, width, height in pixels of the desktop): 2 the cursor,
/// 1 only the element, 0 neither.
int32_t ds5_tree_caret(void *tree, double rect[4]);
int32_t ds5_tree_parent(void *tree, void *element, ds5_tree_visitor visit, void *context);

int32_t ds5_tree_invoke(void *element);
int32_t ds5_tree_toggle(void *element);
int32_t ds5_tree_select(void *element);
/// Opened when closed, closed when open.
int32_t ds5_tree_expand(void *element);
int32_t ds5_tree_focus(void *element);
int32_t ds5_tree_context_menu(void *element);
int32_t ds5_tree_set_value(void *element, const wchar_t *value);
/// One small step up (1) or down (-1).
int32_t ds5_tree_step(void *element, int32_t direction);
/// 1: some text is selected, 0: none, -1: it does not say.
int32_t ds5_tree_has_selection(void *element);
void ds5_tree_release(void *element);
