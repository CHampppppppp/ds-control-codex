// See include/CWinTree.h.
#define COBJMACROS
#include <windows.h>
#include <oleauto.h>
#include <UIAutomation.h>
#include "CWinTree.h"

// The header declares these `extern`; written out so nothing depends on which import library carries them.
static const GUID class8 = {0xe22ad333, 0xb25f, 0x460c, {0x83, 0xd0, 0x05, 0x81, 0x10, 0x73, 0x95, 0xc9}};
static const GUID automation2 = {0x34723aff, 0x0c9d, 0x49d0, {0x98, 0x96, 0x7a, 0xb5, 0x2d, 0xf8, 0xcd, 0x8a}};
static const GUID element3 = {0x8471df34, 0xaee0, 0x4a01, {0xa7, 0xde, 0x7d, 0xb9, 0xaf, 0x12, 0xc2, 0x96}};

typedef struct {
    IUIAutomation2 *uia;
    IUIAutomationCacheRequest *subtree, *single;
    IUIAutomationTreeWalker *walker;
} tree;

static HRESULT request(tree *t, int whole, IUIAutomationCacheRequest **made) {
    static const PROPERTYID properties[] = {
        UIA_RuntimeIdPropertyId, UIA_ControlTypePropertyId, UIA_BoundingRectanglePropertyId, UIA_ProcessIdPropertyId, UIA_NamePropertyId, UIA_HelpTextPropertyId,
        UIA_AutomationIdPropertyId, UIA_IsEnabledPropertyId, UIA_HasKeyboardFocusPropertyId, UIA_IsKeyboardFocusablePropertyId,
        UIA_IsPasswordPropertyId, UIA_IsInvokePatternAvailablePropertyId, UIA_IsTogglePatternAvailablePropertyId,
        UIA_IsSelectionItemPatternAvailablePropertyId, UIA_IsExpandCollapsePatternAvailablePropertyId,
        UIA_ExpandCollapseExpandCollapseStatePropertyId, UIA_IsValuePatternAvailablePropertyId, UIA_ValueValuePropertyId, UIA_IsTextPatternAvailablePropertyId,
        UIA_ValueIsReadOnlyPropertyId, UIA_IsRangeValuePatternAvailablePropertyId, UIA_RangeValueValuePropertyId,
        UIA_RangeValueIsReadOnlyPropertyId, UIA_ToggleToggleStatePropertyId, UIA_SelectionItemIsSelectedPropertyId,
        UIA_ScrollVerticallyScrollablePropertyId, UIA_ScrollHorizontallyScrollablePropertyId,
        UIA_ScrollVerticalScrollPercentPropertyId, UIA_ScrollHorizontalScrollPercentPropertyId, UIA_HeadingLevelPropertyId, UIA_IsDialogPropertyId,
    };
    IUIAutomationCacheRequest *r = NULL;
    IUIAutomationCondition *view = NULL, *seen = NULL, *both = NULL;
    HRESULT result = IUIAutomation2_CreateCacheRequest(t->uia, &r);
    if (FAILED(result)) return result;
    // An older system does not know the newest properties: it goes without them.
    for (size_t i = 0; i < sizeof properties / sizeof *properties; i++) IUIAutomationCacheRequest_AddProperty(r, properties[i]);
    result = IUIAutomationCacheRequest_put_TreeScope(r, whole ? TreeScope_Subtree : TreeScope_Element);
    if (SUCCEEDED(result)) result = IUIAutomation2_get_ControlViewCondition(t->uia, &view);
    if (SUCCEEDED(result) && whole) {
        VARIANT no = {0};
        no.vt = VT_BOOL;
        no.boolVal = VARIANT_FALSE;
        result = IUIAutomation2_CreatePropertyCondition(t->uia, UIA_IsOffscreenPropertyId, no, &seen);
        if (SUCCEEDED(result)) result = IUIAutomation2_CreateAndCondition(t->uia, view, seen, &both);
    }
    if (SUCCEEDED(result)) result = IUIAutomationCacheRequest_put_TreeFilter(r, both ? both : view);
    if (both) IUIAutomationCondition_Release(both);
    if (seen) IUIAutomationCondition_Release(seen);
    if (view) IUIAutomationCondition_Release(view);
    if (SUCCEEDED(result)) *made = r; else IUIAutomationCacheRequest_Release(r);
    return result;
}

int32_t ds5_tree_open(void **out) {
    *out = NULL;
    HRESULT result = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(result)) return result;
    tree *t = calloc(1, sizeof *t);
    result = t ? CoCreateInstance(&class8, NULL, CLSCTX_INPROC_SERVER, &automation2, (void **)&t->uia) : E_OUTOFMEMORY;
    // Focusing an element does not have to bring its window forward by itself: whoever acts has seen to that.
    if (SUCCEEDED(result)) result = request(t, 1, &t->subtree);
    if (SUCCEEDED(result)) result = request(t, 0, &t->single);
    if (SUCCEEDED(result)) result = IUIAutomation2_get_ControlViewWalker(t->uia, &t->walker);
    if (SUCCEEDED(result)) { *out = t; return result; }
    ds5_tree_close(t);
    return result;
}
void ds5_tree_close(void *handle) {
    tree *t = handle;
    if (t) {
        if (t->walker) IUIAutomationTreeWalker_Release(t->walker);
        if (t->single) IUIAutomationCacheRequest_Release(t->single);
        if (t->subtree) IUIAutomationCacheRequest_Release(t->subtree);
        if (t->uia) IUIAutomation2_Release(t->uia);
        free(t);
    }
    CoUninitialize();
}
int32_t ds5_tree_timeouts(void *handle, uint32_t connection, uint32_t transaction) {
    HRESULT result = IUIAutomation2_put_ConnectionTimeout(((tree *)handle)->uia, connection);
    return FAILED(result) ? result : IUIAutomation2_put_TransactionTimeout(((tree *)handle)->uia, transaction);
}

// MARK: reading

/// The cached value; its own default is as good as none.
static VARIANT cached(IUIAutomationElement *e, PROPERTYID id) {
    VARIANT v;
    VariantInit(&v);
    if (FAILED(IUIAutomationElement_GetCachedPropertyValue(e, id, &v))) VariantInit(&v);
    return v;
}
static int yes(IUIAutomationElement *e, PROPERTYID id) {
    VARIANT v = cached(e, id);
    int set = v.vt == VT_BOOL && v.boolVal != VARIANT_FALSE;
    VariantClear(&v);
    return set;
}
static int32_t whole(IUIAutomationElement *e, PROPERTYID id, int32_t otherwise) {
    VARIANT v = cached(e, id);
    int32_t number = v.vt == VT_I4 ? v.lVal : otherwise;
    VariantClear(&v);
    return number;
}
static double real(IUIAutomationElement *e, PROPERTYID id) {
    VARIANT v = cached(e, id);
    double number = v.vt == VT_R8 ? v.dblVal : 0;
    VariantClear(&v);
    return number;
}
static const wchar_t *words(VARIANT *v) { return v->vt == VT_BSTR && v->bstrVal ? v->bstrVal : L""; }

static HRESULT tell(IUIAutomationElement *e, int32_t depth, ds5_tree_visitor visit, void *context) {
    static const struct { PROPERTYID id; uint32_t flag; } flags[] = {
        {UIA_IsEnabledPropertyId, DS5_TREE_ENABLED}, {UIA_HasKeyboardFocusPropertyId, DS5_TREE_FOCUSED},
        {UIA_IsKeyboardFocusablePropertyId, DS5_TREE_FOCUSABLE}, {UIA_IsPasswordPropertyId, DS5_TREE_PASSWORD},
        {UIA_IsInvokePatternAvailablePropertyId, DS5_TREE_INVOKE}, {UIA_IsTogglePatternAvailablePropertyId, DS5_TREE_TOGGLE},
        {UIA_IsSelectionItemPatternAvailablePropertyId, DS5_TREE_SELECTABLE}, {UIA_IsValuePatternAvailablePropertyId, DS5_TREE_VALUE},
        {UIA_IsRangeValuePatternAvailablePropertyId, DS5_TREE_RANGE}, {UIA_IsDialogPropertyId, DS5_TREE_DIALOG}, {UIA_IsTextPatternAvailablePropertyId, DS5_TREE_TEXT},
    };
    ds5_tree_node node = {0};
    CONTROLTYPEID type = 0;
    RECT box = {0};
    HRESULT result = IUIAutomationElement_get_CachedControlType(e, &type);
    if (FAILED(result)) return result;
    IUIAutomationElement_get_CachedBoundingRectangle(e, &box);
    node.type = type;
    node.left = box.left; node.top = box.top; node.right = box.right; node.bottom = box.bottom;
    for (size_t i = 0; i < sizeof flags / sizeof *flags; i++) if (yes(e, flags[i].id)) node.flags |= flags[i].flag;
    if (yes(e, UIA_IsExpandCollapsePatternAvailablePropertyId)
        && whole(e, UIA_ExpandCollapseExpandCollapseStatePropertyId, ExpandCollapseState_LeafNode) != ExpandCollapseState_LeafNode) node.flags |= DS5_TREE_EXPAND;
    if (node.flags & DS5_TREE_VALUE ? yes(e, UIA_ValueIsReadOnlyPropertyId) : node.flags & DS5_TREE_RANGE && yes(e, UIA_RangeValueIsReadOnlyPropertyId)) node.flags |= DS5_TREE_READ_ONLY;
    if (node.flags & DS5_TREE_SELECTABLE && yes(e, UIA_SelectionItemIsSelectedPropertyId)) node.flags |= DS5_TREE_SELECTED;
    if (yes(e, UIA_ScrollVerticallyScrollablePropertyId)) { node.flags |= DS5_TREE_SCROLL_V; node.scroll_v = real(e, UIA_ScrollVerticalScrollPercentPropertyId); }
    if (yes(e, UIA_ScrollHorizontallyScrollablePropertyId)) { node.flags |= DS5_TREE_SCROLL_H; node.scroll_h = real(e, UIA_ScrollHorizontalScrollPercentPropertyId); }
    int32_t level = whole(e, UIA_HeadingLevelPropertyId, HeadingLevel_None);
    if (level > HeadingLevel_None && level <= HeadingLevel9) node.flags |= DS5_TREE_HEADING;
    if (node.flags & DS5_TREE_TOGGLE) node.toggle = whole(e, UIA_ToggleToggleStatePropertyId, 0);
    if (node.flags & DS5_TREE_RANGE) node.range = real(e, UIA_RangeValueValuePropertyId);
    node.process = whole(e, UIA_ProcessIdPropertyId, 0);

    VARIANT name = cached(e, UIA_NamePropertyId), value = cached(e, UIA_ValueValuePropertyId), help = cached(e, UIA_HelpTextPropertyId),
            automation = cached(e, UIA_AutomationIdPropertyId);
    node.name = words(&name); node.value = words(&value); node.help = words(&help); node.automation_id = words(&automation);
    SAFEARRAY *id = NULL;
    int32_t *numbers = NULL;
    LONG low = 0, high = -1;
    if (SUCCEEDED(IUIAutomationElement_GetRuntimeId(e, &id)) && id && SUCCEEDED(SafeArrayAccessData(id, (void **)&numbers))) {
        SafeArrayGetLBound(id, 1, &low);
        SafeArrayGetUBound(id, 1, &high);
        node.id = numbers;
        node.id_count = high - low + 1;
    }
    IUIAutomationElement_AddRef(e);
    visit(context, e, depth, &node);
    if (numbers) SafeArrayUnaccessData(id);
    if (id) SafeArrayDestroy(id);
    VariantClear(&name); VariantClear(&value); VariantClear(&help); VariantClear(&automation);
    return S_OK;
}

static HRESULT walk(IUIAutomationElement *e, int32_t depth, ds5_tree_visitor visit, void *context) {
    HRESULT result = tell(e, depth, visit, context);
    IUIAutomationElementArray *children = NULL;
    int count = 0;
    // Deeper than anything is read: the stack stays small.
    if (FAILED(result) || depth >= 100 || FAILED(IUIAutomationElement_GetCachedChildren(e, &children)) || !children) return result;
    IUIAutomationElementArray_get_Length(children, &count);
    for (int i = 0; i < count; i++) {
        IUIAutomationElement *child = NULL;
        if (FAILED(IUIAutomationElementArray_GetElement(children, i, &child)) || !child) continue;
        walk(child, depth + 1, visit, context);
        IUIAutomationElement_Release(child);
    }
    IUIAutomationElementArray_Release(children);
    return result;
}
static int32_t give(HRESULT result, IUIAutomationElement *e, int deep, ds5_tree_visitor visit, void *context) {
    if (SUCCEEDED(result) && e) result = deep ? walk(e, 0, visit, context) : tell(e, 0, visit, context);
    if (e) IUIAutomationElement_Release(e);
    return result;
}

int32_t ds5_tree_read_window(void *handle, void *window, ds5_tree_visitor visit, void *context) {
    tree *t = handle;
    IUIAutomationElement *e = NULL;
    HRESULT result = IUIAutomation2_ElementFromHandleBuildCache(t->uia, (UIA_HWND)window, t->subtree, &e);
    return give(result, e, 1, visit, context);
}
int32_t ds5_tree_read_element(void *handle, void *element, ds5_tree_visitor visit, void *context) {
    IUIAutomationElement *e = NULL;
    HRESULT result = IUIAutomationElement_BuildUpdatedCache((IUIAutomationElement *)element, ((tree *)handle)->subtree, &e);
    return give(result, e, 1, visit, context);
}
int32_t ds5_tree_at(void *handle, int32_t x, int32_t y, ds5_tree_visitor visit, void *context) {
    tree *t = handle;
    IUIAutomationElement *e = NULL;
    POINT point = {x, y};
    HRESULT result = IUIAutomation2_ElementFromPointBuildCache(t->uia, point, t->single, &e);
    return give(result, e, 0, visit, context);
}
int32_t ds5_tree_focused(void *handle, ds5_tree_visitor visit, void *context) {
    tree *t = handle;
    IUIAutomationElement *e = NULL;
    HRESULT result = IUIAutomation2_GetFocusedElementBuildCache(t->uia, t->single, &e);
    return give(result, e, 0, visit, context);
}
int32_t ds5_tree_parent(void *handle, void *element, ds5_tree_visitor visit, void *context) {
    tree *t = handle;
    IUIAutomationElement *e = NULL;
    HRESULT result = IUIAutomationTreeWalker_GetParentElementBuildCache(t->walker, (IUIAutomationElement *)element, t->single, &e);
    return give(result, e, 0, visit, context);
}

// MARK: acting

#define PATTERN(kind, use) \
    IUIAutomation##kind##Pattern *pattern = NULL; \
    HRESULT result = IUIAutomationElement_GetCurrentPattern((IUIAutomationElement *)element, UIA_##kind##PatternId, (IUnknown **)&pattern); \
    if (SUCCEEDED(result) && !pattern) result = E_NOINTERFACE; \
    if (SUCCEEDED(result)) { use; IUIAutomation##kind##Pattern_Release(pattern); }

int32_t ds5_tree_invoke(void *element) { PATTERN(Invoke, result = IUIAutomationInvokePattern_Invoke(pattern)) return result; }
int32_t ds5_tree_toggle(void *element) { PATTERN(Toggle, result = IUIAutomationTogglePattern_Toggle(pattern)) return result; }
int32_t ds5_tree_select(void *element) { PATTERN(SelectionItem, result = IUIAutomationSelectionItemPattern_Select(pattern)) return result; }
int32_t ds5_tree_expand(void *element) {
    enum ExpandCollapseState state = ExpandCollapseState_Collapsed;
    PATTERN(ExpandCollapse, IUIAutomationExpandCollapsePattern_get_CurrentExpandCollapseState(pattern, &state);
            result = state == ExpandCollapseState_Expanded ? IUIAutomationExpandCollapsePattern_Collapse(pattern) : IUIAutomationExpandCollapsePattern_Expand(pattern))
    return result;
}
int32_t ds5_tree_focus(void *element) { return IUIAutomationElement_SetFocus((IUIAutomationElement *)element); }
int32_t ds5_tree_context_menu(void *element) {
    IUIAutomationElement3 *e = NULL;
    HRESULT result = IUIAutomationElement_QueryInterface((IUIAutomationElement *)element, &element3, (void **)&e);
    if (FAILED(result)) return result;
    result = IUIAutomationElement3_ShowContextMenu(e);
    IUIAutomationElement3_Release(e);
    return result;
}
/* Many fields leave the caret before a text set this way; whoever writes on expects it behind. */
static void caret_to_end(void *element) {
    PATTERN(Text, IUIAutomationTextRange *range = NULL;
            if (SUCCEEDED(IUIAutomationTextPattern_get_DocumentRange(pattern, &range)) && range) {
                IUIAutomationTextRange_MoveEndpointByRange(range, TextPatternRangeEndpoint_Start, range, TextPatternRangeEndpoint_End);
                IUIAutomationTextRange_Select(range);
                IUIAutomationTextRange_Release(range);
            })
    if (SUCCEEDED(result)) return;
    /* The system's own edit box, which has no text to select for UI Automation. */
    UIA_HWND window = NULL;
    wchar_t name[128] = L"";
    if (FAILED(IUIAutomationElement_get_CurrentNativeWindowHandle((IUIAutomationElement *)element, &window)) || !window) return;
    GetClassNameW((HWND)window, name, 128);
    CharUpperW(name);
    if (wcsstr(name, L"EDIT")) SendMessageTimeoutW((HWND)window, EM_SETSEL, (WPARAM)INT_MAX, (LPARAM)INT_MAX, SMTO_ABORTIFHUNG, 200, NULL);
}
int32_t ds5_tree_set_value(void *element, const wchar_t *value) {
    BSTR text = SysAllocString(value);
    PATTERN(Value, result = IUIAutomationValuePattern_SetValue(pattern, text))
    SysFreeString(text);
    if (result == 0) caret_to_end(element);
    return result;
}
int32_t ds5_tree_step(void *element, int32_t direction) {
    double now = 0, low = 0, high = 0, step = 0;
    PATTERN(RangeValue, IUIAutomationRangeValuePattern_get_CurrentValue(pattern, &now);
            IUIAutomationRangeValuePattern_get_CurrentMinimum(pattern, &low);
            IUIAutomationRangeValuePattern_get_CurrentMaximum(pattern, &high);
            IUIAutomationRangeValuePattern_get_CurrentSmallChange(pattern, &step);
            if (!(step > 0)) step = (high - low) / 10;
            now += direction * step;
            if (high > low) now = now < low ? low : now > high ? high : now;
            result = IUIAutomationRangeValuePattern_SetValue(pattern, now))
    return result;
}
int32_t ds5_tree_has_selection(void *element) {
    int32_t answer = -1;
    PATTERN(Text, IUIAutomationTextRangeArray *ranges = NULL;
            int count = 0;
            if (SUCCEEDED(IUIAutomationTextPattern_GetSelection(pattern, &ranges)) && ranges) {
                answer = 0;
                IUIAutomationTextRangeArray_get_Length(ranges, &count);
                for (int i = 0; i < count && !answer; i++) {
                    IUIAutomationTextRange *range = NULL;
                    BSTR text = NULL;
                    if (FAILED(IUIAutomationTextRangeArray_GetElement(ranges, i, &range)) || !range) continue;
                    if (SUCCEEDED(IUIAutomationTextRange_GetText(range, 1, &text)) && text && SysStringLen(text)) answer = 1;
                    SysFreeString(text);
                    IUIAutomationTextRange_Release(range);
                }
                IUIAutomationTextRangeArray_Release(ranges);
            })
    (void)result;
    return answer;
}
void ds5_tree_release(void *element) { if (element) IUIAutomationElement_Release((IUIAutomationElement *)element); }

// MARK: the text cursor

static const GUID text2 = {0x506a921a, 0xfcc9, 0x409f, {0xb2, 0x3b, 0x37, 0xeb, 0x74, 0x10, 0x68, 0x72}};

/// The first box of a range, in pixels of the desktop; 0 when it has none.
static int first_box(IUIAutomationTextRange *range, double rect[4]) {
    SAFEARRAY *boxes = NULL;
    int found = 0;
    if (SUCCEEDED(IUIAutomationTextRange_GetBoundingRectangles(range, &boxes)) && boxes) {
        double *values = NULL;
        LONG upper = -1;
        SafeArrayGetUBound(boxes, 1, &upper);
        if (upper >= 3 && SUCCEEDED(SafeArrayAccessData(boxes, (void **)&values))) {
            for (int i = 0; i < 4; i++) rect[i] = values[i];
            found = 1;
            SafeArrayUnaccessData(boxes);
        }
        SafeArrayDestroy(boxes);
    }
    return found;
}

int32_t ds5_tree_caret(void *handle, double rect[4]) {
    tree *t = handle;
    IUIAutomationElement *e = NULL;
    IUIAutomationTextPattern2 *text = NULL;
    IUIAutomationTextRange *range = NULL;
    BOOL active = FALSE;
    int32_t found = 0;
    if (FAILED(IUIAutomation2_GetFocusedElement(t->uia, &e)) || !e) return 0;
    if (SUCCEEDED(IUIAutomationElement_GetCurrentPatternAs(e, UIA_TextPattern2Id, &text2, (void **)&text)) && text &&
        SUCCEEDED(IUIAutomationTextPattern2_GetCaretRange(text, &active, &range)) && range) {
        // An empty range at the end of the text has no box: the character before it has.
        if (first_box(range, rect)) found = 2;
        else if (SUCCEEDED(IUIAutomationTextRange_MoveEndpointByUnit(range, TextPatternRangeEndpoint_Start, TextUnit_Character, -1, NULL)) && first_box(range, rect)) {
            rect[0] += rect[2]; rect[2] = 1; found = 2;
        }
    }
    if (!found) {
        RECT box;
        if (SUCCEEDED(IUIAutomationElement_get_CurrentBoundingRectangle(e, &box)) && box.right > box.left && box.bottom > box.top) {
            rect[0] = box.left; rect[1] = box.top; rect[2] = box.right - box.left; rect[3] = box.bottom - box.top;
            found = 1;
        }
    }
    if (range) IUIAutomationTextRange_Release(range);
    if (text) IUIAutomationTextPattern2_Release(text);
    IUIAutomationElement_Release(e);
    return found;
}
