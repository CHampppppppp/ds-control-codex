// See include/CWinWeb.h. The WebView2 SDK is not in the repository: scripts/win/webview2.ps1 puts it in .build/webview2.
#define COBJMACROS
#define CINTERFACE
#include <windows.h>
#include <shlwapi.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#if !__has_include(<WebView2.h>)
#error the WebView2 SDK is not here: powershell -ExecutionPolicy Bypass -File scripts/win/webview2.ps1
#endif
#include <WebView2.h>
#include "CWinWeb.h"

// The browser version this SDK (1.0.4314.35) was made for. The options object has to say it; the SDK's own helper takes
// it from CORE_WEBVIEW_TARGET_PRODUCT_VERSION in WebView2EnvironmentOptions.h, which is C++ only.
#define DS5_TARGET_VERSION L"156.0.4314.35"

static LPWSTR copy_text(const wchar_t *text) {
    if (!text) return NULL;
    size_t bytes = (wcslen(text) + 1) * sizeof(wchar_t);
    LPWSTR copy = CoTaskMemAlloc(bytes);
    if (copy) memcpy(copy, text, bytes);
    return copy;
}

static int32_t give_text(LPWSTR owned, wchar_t *text, int32_t capacity) {
    if (!owned) return E_FAIL;
    HRESULT result = wcslen(owned) < (size_t)capacity ? S_OK : HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    if (SUCCEEDED(result)) wcscpy_s(text, (size_t)capacity, owned);
    CoTaskMemFree(owned);
    return result;
}

// ---- the custom scheme's registration (ICoreWebView2CustomSchemeRegistration)

typedef struct ds5_scheme {
    const ICoreWebView2CustomSchemeRegistrationVtbl *lpVtbl;
    LONG references;
    LPWSTR name;
    LPWSTR origin;
} ds5_scheme;

static HRESULT STDMETHODCALLTYPE scheme_query(ICoreWebView2CustomSchemeRegistration *this, REFIID iid, void **object) {
    if (!object) return E_POINTER;
    *object = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_ICoreWebView2CustomSchemeRegistration)) return E_NOINTERFACE;
    InterlockedIncrement(&((ds5_scheme *)this)->references);
    *object = this;
    return S_OK;
}
static ULONG STDMETHODCALLTYPE scheme_add(ICoreWebView2CustomSchemeRegistration *this) {
    return InterlockedIncrement(&((ds5_scheme *)this)->references);
}
static ULONG STDMETHODCALLTYPE scheme_release(ICoreWebView2CustomSchemeRegistration *this) {
    ds5_scheme *self = (ds5_scheme *)this;
    LONG left = InterlockedDecrement(&self->references);
    if (left == 0) {
        CoTaskMemFree(self->name);
        CoTaskMemFree(self->origin);
        free(self);
    }
    return left;
}
static HRESULT STDMETHODCALLTYPE scheme_get_name(ICoreWebView2CustomSchemeRegistration *this, LPWSTR *name) {
    if (!name) return E_POINTER;
    *name = copy_text(((ds5_scheme *)this)->name);
    return *name ? S_OK : E_OUTOFMEMORY;
}
static HRESULT STDMETHODCALLTYPE scheme_get_true(ICoreWebView2CustomSchemeRegistration *this, BOOL *value) {
    (void)this;
    if (!value) return E_POINTER;
    *value = TRUE;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE scheme_put_ignored(ICoreWebView2CustomSchemeRegistration *this, BOOL value) {
    (void)this;
    (void)value;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE scheme_get_origins(ICoreWebView2CustomSchemeRegistration *this, UINT32 *count, LPWSTR **origins) {
    ds5_scheme *self = (ds5_scheme *)this;
    if (!count || !origins) return E_POINTER;
    *count = 0;
    *origins = NULL;
    if (!self->origin) return S_OK;
    LPWSTR *list = CoTaskMemAlloc(sizeof(LPWSTR));
    if (!list) return E_OUTOFMEMORY;
    list[0] = copy_text(self->origin);
    if (!list[0]) {
        CoTaskMemFree(list);
        return E_OUTOFMEMORY;
    }
    *count = 1;
    *origins = list;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE scheme_set_origins(ICoreWebView2CustomSchemeRegistration *this, UINT32 count, LPCWSTR *origins) {
    (void)this;
    (void)count;
    (void)origins;
    return S_OK;
}
static const ICoreWebView2CustomSchemeRegistrationVtbl scheme_vtable = {
    .QueryInterface = scheme_query, .AddRef = scheme_add, .Release = scheme_release,
    .get_SchemeName = scheme_get_name,
    .get_TreatAsSecure = scheme_get_true, .put_TreatAsSecure = scheme_put_ignored,
    .GetAllowedOrigins = scheme_get_origins, .SetAllowedOrigins = scheme_set_origins,
    .get_HasAuthorityComponent = scheme_get_true, .put_HasAuthorityComponent = scheme_put_ignored
};

// ---- the environment's options (ICoreWebView2EnvironmentOptions and ICoreWebView2EnvironmentOptions4 on one object)

typedef struct ds5_options {
    const ICoreWebView2EnvironmentOptionsVtbl *options;
    const ICoreWebView2EnvironmentOptions4Vtbl *options4;
    LONG references;
    LPWSTR arguments;
    LPWSTR language;
    ds5_scheme *scheme;
} ds5_options;

static HRESULT options_query(ds5_options *self, REFIID iid, void **object) {
    if (!object) return E_POINTER;
    *object = NULL;
    if (IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &IID_ICoreWebView2EnvironmentOptions)) *object = &self->options;
    else if (IsEqualIID(iid, &IID_ICoreWebView2EnvironmentOptions4)) *object = &self->options4;
    else return E_NOINTERFACE;      // the later option interfaces: the runtime then uses its defaults
    InterlockedIncrement(&self->references);
    return S_OK;
}
static ULONG options_release(ds5_options *self) {
    LONG left = InterlockedDecrement(&self->references);
    if (left == 0) {
        if (self->scheme) scheme_release((ICoreWebView2CustomSchemeRegistration *)self->scheme);
        CoTaskMemFree(self->arguments);
        CoTaskMemFree(self->language);
        free(self);
    }
    return left;
}
static ds5_options *options_of(ICoreWebView2EnvironmentOptions *this) { return (ds5_options *)this; }
static ds5_options *options_of4(ICoreWebView2EnvironmentOptions4 *this) {
    return (ds5_options *)((char *)this - offsetof(ds5_options, options4));
}

static HRESULT STDMETHODCALLTYPE options1_query(ICoreWebView2EnvironmentOptions *this, REFIID iid, void **object) {
    return options_query(options_of(this), iid, object);
}
static ULONG STDMETHODCALLTYPE options1_add(ICoreWebView2EnvironmentOptions *this) {
    return InterlockedIncrement(&options_of(this)->references);
}
static ULONG STDMETHODCALLTYPE options1_release(ICoreWebView2EnvironmentOptions *this) { return options_release(options_of(this)); }
static HRESULT STDMETHODCALLTYPE options_get_arguments(ICoreWebView2EnvironmentOptions *this, LPWSTR *value) {
    if (!value) return E_POINTER;
    *value = copy_text(options_of(this)->arguments);
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE options_get_language(ICoreWebView2EnvironmentOptions *this, LPWSTR *value) {
    if (!value) return E_POINTER;
    *value = copy_text(options_of(this)->language);      // NULL: the system's display language
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE options_get_target(ICoreWebView2EnvironmentOptions *this, LPWSTR *value) {
    (void)this;
    if (!value) return E_POINTER;
    *value = copy_text(DS5_TARGET_VERSION);
    return *value ? S_OK : E_OUTOFMEMORY;
}
static HRESULT STDMETHODCALLTYPE options_put_text(ICoreWebView2EnvironmentOptions *this, LPCWSTR value) {
    (void)this;
    (void)value;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE options_get_sign_on(ICoreWebView2EnvironmentOptions *this, BOOL *allow) {
    (void)this;
    if (!allow) return E_POINTER;
    *allow = FALSE;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE options_put_sign_on(ICoreWebView2EnvironmentOptions *this, BOOL allow) {
    (void)this;
    (void)allow;
    return S_OK;
}
static const ICoreWebView2EnvironmentOptionsVtbl options_vtable = {
    .QueryInterface = options1_query, .AddRef = options1_add, .Release = options1_release,
    .get_AdditionalBrowserArguments = options_get_arguments, .put_AdditionalBrowserArguments = options_put_text,
    .get_Language = options_get_language, .put_Language = options_put_text,
    .get_TargetCompatibleBrowserVersion = options_get_target, .put_TargetCompatibleBrowserVersion = options_put_text,
    .get_AllowSingleSignOnUsingOSPrimaryAccount = options_get_sign_on,
    .put_AllowSingleSignOnUsingOSPrimaryAccount = options_put_sign_on
};

static HRESULT STDMETHODCALLTYPE options4_query(ICoreWebView2EnvironmentOptions4 *this, REFIID iid, void **object) {
    return options_query(options_of4(this), iid, object);
}
static ULONG STDMETHODCALLTYPE options4_add(ICoreWebView2EnvironmentOptions4 *this) {
    return InterlockedIncrement(&options_of4(this)->references);
}
static ULONG STDMETHODCALLTYPE options4_release(ICoreWebView2EnvironmentOptions4 *this) { return options_release(options_of4(this)); }
static HRESULT STDMETHODCALLTYPE options4_get_schemes(
    ICoreWebView2EnvironmentOptions4 *this, UINT32 *count, ICoreWebView2CustomSchemeRegistration ***registrations) {
    ds5_options *self = options_of4(this);
    if (!count || !registrations) return E_POINTER;
    *count = 0;
    *registrations = NULL;
    if (!self->scheme) return S_OK;
    ICoreWebView2CustomSchemeRegistration **list = CoTaskMemAlloc(sizeof *list);
    if (!list) return E_OUTOFMEMORY;
    list[0] = (ICoreWebView2CustomSchemeRegistration *)self->scheme;
    scheme_add(list[0]);
    *count = 1;
    *registrations = list;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE options4_set_schemes(
    ICoreWebView2EnvironmentOptions4 *this, UINT32 count, ICoreWebView2CustomSchemeRegistration **registrations) {
    (void)this;
    (void)count;
    (void)registrations;
    return S_OK;
}
static const ICoreWebView2EnvironmentOptions4Vtbl options4_vtable = {
    .QueryInterface = options4_query, .AddRef = options4_add, .Release = options4_release,
    .GetCustomSchemeRegistrations = options4_get_schemes, .SetCustomSchemeRegistrations = options4_set_schemes
};

static ds5_options *options_create(const wchar_t *scheme, const wchar_t *origin, const wchar_t *arguments, const wchar_t *language) {
    ds5_options *self = calloc(1, sizeof *self);
    if (!self) return NULL;
    self->options = &options_vtable;
    self->options4 = &options4_vtable;
    self->references = 1;
    self->arguments = copy_text(arguments);
    self->language = copy_text(language);
    if (scheme) {
        ds5_scheme *registration = calloc(1, sizeof *registration);
        if (registration) {
            registration->lpVtbl = &scheme_vtable;
            registration->references = 1;
            registration->name = copy_text(scheme);
            registration->origin = copy_text(origin);
            self->scheme = registration;
        }
    }
    return self;
}

// ---- callback objects. WebView2's handler interfaces are all IUnknown plus one Invoke, in two shapes.

typedef struct ds5_web {
    LONG references;        // the caller's, and one for each callback object that is alive
    int closed;
    ds5_web_events events;
    HWND window;
    ICoreWebView2Environment *environment;
    ICoreWebView2Controller *controller;
    ICoreWebView2 *view;
    int answered;
} ds5_web;

static void web_release(ds5_web *web) {
    if (InterlockedDecrement(&web->references) == 0) free(web);
}

enum {
    KIND_ENVIRONMENT, KIND_CONTROLLER, KIND_SCRIPT,       // Invoke(HRESULT, value)
    KIND_MESSAGE, KIND_NAVIGATED, KIND_RESOURCE, KIND_FAILED, KIND_STARTING, KIND_WINDOW, KIND_PERMISSION       // Invoke(sender, args)
};

typedef struct ds5_handler {
    const void *vtable;
    LONG references;
    const IID *iid;
    int kind;
    ds5_web *web;       // NULL for KIND_ENVIRONMENT
    void *context;      // KIND_ENVIRONMENT, KIND_SCRIPT
    void *done;
} ds5_handler;

static HRESULT STDMETHODCALLTYPE handler_query(ds5_handler *self, REFIID iid, void **object) {
    if (!object) return E_POINTER;
    *object = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, self->iid)) return E_NOINTERFACE;
    InterlockedIncrement(&self->references);
    *object = self;
    return S_OK;
}
static ULONG STDMETHODCALLTYPE handler_add(ds5_handler *self) { return InterlockedIncrement(&self->references); }
static ULONG STDMETHODCALLTYPE handler_release(ds5_handler *self) {
    LONG left = InterlockedDecrement(&self->references);
    if (left == 0) {
        if (self->web) web_release(self->web);
        free(self);
    }
    return left;
}

static HRESULT subscribe(ds5_web *web);
static void settle(ds5_web *web);

static HRESULT STDMETHODCALLTYPE handler_completed(ds5_handler *self, HRESULT result, void *value) {
    ds5_web *web = self->web;
    switch (self->kind) {
    case KIND_ENVIRONMENT:
        if (SUCCEEDED(result) && value) ICoreWebView2Environment_AddRef((ICoreWebView2Environment *)value);
        ((void (*)(void *, int32_t, void *))self->done)(self->context, result, SUCCEEDED(result) ? value : NULL);
        break;
    case KIND_CONTROLLER:
        if (web->closed) break;
        if (SUCCEEDED(result) && !value) result = E_FAIL;
        if (SUCCEEDED(result)) {
            web->controller = value;
            ICoreWebView2Controller_AddRef(web->controller);
        }
        if (SUCCEEDED(result)) result = ICoreWebView2Controller_get_CoreWebView2(web->controller, &web->view);
        if (SUCCEEDED(result)) settle(web);
        if (SUCCEEDED(result)) result = subscribe(web);
        web->events.created(web->events.context, result);
        break;
    case KIND_SCRIPT:
        if (self->done && !(web && web->closed)) {
            ((void (*)(void *, int32_t, const wchar_t *))self->done)(self->context, result, (const wchar_t *)value);
        }
        break;
    }
    return S_OK;
}

/// 1 when the message brought files: it is only about them.
static int hand_over_files(ds5_web *web, void *args) {
    ICoreWebView2WebMessageReceivedEventArgs2 *args2 = NULL;
    ICoreWebView2ObjectCollectionView *objects = NULL;
    UINT32 count = 0, files = 0;
    if (FAILED(ICoreWebView2WebMessageReceivedEventArgs_QueryInterface((ICoreWebView2WebMessageReceivedEventArgs *)args, &IID_ICoreWebView2WebMessageReceivedEventArgs2, (void **)&args2))) return 0;
    ICoreWebView2WebMessageReceivedEventArgs2_get_AdditionalObjects(args2, &objects);
    if (objects) ICoreWebView2ObjectCollectionView_get_Count(objects, &count);
    for (UINT32 i = 0; i < count; i++) {
        IUnknown *object = NULL;
        ICoreWebView2File *file = NULL;
        LPWSTR path = NULL;
        if (FAILED(ICoreWebView2ObjectCollectionView_GetValueAtIndex(objects, i, &object)) || !object) continue;
        if (SUCCEEDED(IUnknown_QueryInterface(object, &IID_ICoreWebView2File, (void **)&file))) {
            if (SUCCEEDED(ICoreWebView2File_get_Path(file, &path)) && path) web->events.file(web->events.context, path, files++ == 0);
            CoTaskMemFree(path);
            ICoreWebView2File_Release(file);
        }
        IUnknown_Release(object);
    }
    if (objects) ICoreWebView2ObjectCollectionView_Release(objects);
    ICoreWebView2WebMessageReceivedEventArgs2_Release(args2);
    return count > 0;
}

typedef struct ds5_opening {
    ICoreWebView2NewWindowRequestedEventArgs *args;
    ICoreWebView2Deferral *deferral;
} ds5_opening;

static HRESULT STDMETHODCALLTYPE handler_event(ds5_handler *self, void *sender, void *args) {
    ds5_web *web = self->web;
    (void)sender;
    if (web->closed) return S_OK;
    void *context = web->events.context;
    switch (self->kind) {
    case KIND_MESSAGE: {
        LPWSTR json = NULL;
        if (hand_over_files(web, args)) break;
        if (SUCCEEDED(ICoreWebView2WebMessageReceivedEventArgs_get_WebMessageAsJson((ICoreWebView2WebMessageReceivedEventArgs *)args, &json)) && json) {
            web->events.message(context, json);
        }
        CoTaskMemFree(json);
        break;
    }
    case KIND_NAVIGATED: {
        BOOL success = FALSE;
        COREWEBVIEW2_WEB_ERROR_STATUS status = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
        ICoreWebView2NavigationCompletedEventArgs_get_IsSuccess((ICoreWebView2NavigationCompletedEventArgs *)args, &success);
        ICoreWebView2NavigationCompletedEventArgs_get_WebErrorStatus((ICoreWebView2NavigationCompletedEventArgs *)args, &status);
        web->events.navigated(context, success ? 1 : 0, (int32_t)status);
        break;
    }
    case KIND_RESOURCE: {
        ICoreWebView2WebResourceRequest *request = NULL;
        LPWSTR uri = NULL;
        if (SUCCEEDED(ICoreWebView2WebResourceRequestedEventArgs_get_Request((ICoreWebView2WebResourceRequestedEventArgs *)args, &request)) && request) {
            ICoreWebView2WebResourceRequest_get_Uri(request, &uri);
            ICoreWebView2WebResourceRequest_Release(request);
        }
        web->answered = 0;
        if (uri) web->events.resource(context, uri, args);
        if (!web->answered) ds5_web_respond(web, args, NULL, 0, 404, L"Not Found", NULL);
        CoTaskMemFree(uri);
        break;
    }
    case KIND_FAILED: {
        COREWEBVIEW2_PROCESS_FAILED_KIND kind = 0;
        ICoreWebView2ProcessFailedEventArgs_get_ProcessFailedKind((ICoreWebView2ProcessFailedEventArgs *)args, &kind);
        web->events.failed(context, (int32_t)kind);
        break;
    }
    case KIND_STARTING: {
        ICoreWebView2NavigationStartingEventArgs *starting = args;
        ICoreWebView2NavigationStartingEventArgs3 *starting3 = NULL;
        COREWEBVIEW2_NAVIGATION_KIND kind = COREWEBVIEW2_NAVIGATION_KIND_NEW_DOCUMENT;
        LPWSTR uri = NULL;
        ICoreWebView2NavigationStartingEventArgs_get_Uri(starting, &uri);
        if (SUCCEEDED(ICoreWebView2NavigationStartingEventArgs_QueryInterface(starting, &IID_ICoreWebView2NavigationStartingEventArgs3, (void **)&starting3))) {
            ICoreWebView2NavigationStartingEventArgs3_get_NavigationKind(starting3, &kind);
            ICoreWebView2NavigationStartingEventArgs3_Release(starting3);
        }
        if (!uri || !web->events.starting(context, uri, kind == COREWEBVIEW2_NAVIGATION_KIND_RELOAD)) {
            ICoreWebView2NavigationStartingEventArgs_put_Cancel(starting, TRUE);
        }
        CoTaskMemFree(uri);
        break;
    }
    case KIND_WINDOW: {
        ICoreWebView2NewWindowRequestedEventArgs *asked = args;
        LPWSTR uri = NULL;
        ds5_opening *opening = web->events.opening ? calloc(1, sizeof *opening) : NULL;
        ICoreWebView2NewWindowRequestedEventArgs_put_Handled(asked, TRUE);
        ICoreWebView2NewWindowRequestedEventArgs_get_Uri(asked, &uri);
        if (opening && uri && SUCCEEDED(ICoreWebView2NewWindowRequestedEventArgs_GetDeferral(asked, &opening->deferral))) {
            opening->args = asked;
            ICoreWebView2NewWindowRequestedEventArgs_AddRef(asked);
            web->events.opening(context, uri, opening);
        } else free(opening);
        CoTaskMemFree(uri);
        break;
    }
    // A copy button pressed with the controller is no press to the browser, which then asks before it writes to the clipboard, and the
    // copy waits for good. DS Control's own pages may; everything else is asked as before.
    case KIND_PERMISSION: {
        static const wchar_t own[] = L"dscontrol://";
        ICoreWebView2PermissionRequestedEventArgs *asked = args;
        COREWEBVIEW2_PERMISSION_KIND kind = COREWEBVIEW2_PERMISSION_KIND_UNKNOWN_PERMISSION;
        LPWSTR uri = NULL;
        ICoreWebView2PermissionRequestedEventArgs_get_PermissionKind(asked, &kind);
        ICoreWebView2PermissionRequestedEventArgs_get_Uri(asked, &uri);
        if (kind == COREWEBVIEW2_PERMISSION_KIND_CLIPBOARD_READ && uri && !wcsncmp(uri, own, wcslen(own))) {
            ICoreWebView2PermissionRequestedEventArgs_put_State(asked, COREWEBVIEW2_PERMISSION_STATE_ALLOW);
        }
        CoTaskMemFree(uri);
        break;
    }
    }
    return S_OK;
}

typedef struct ds5_completed_vtable {
    HRESULT (STDMETHODCALLTYPE *query)(ds5_handler *self, REFIID iid, void **object);
    ULONG (STDMETHODCALLTYPE *add)(ds5_handler *self);
    ULONG (STDMETHODCALLTYPE *release)(ds5_handler *self);
    HRESULT (STDMETHODCALLTYPE *invoke)(ds5_handler *self, HRESULT result, void *value);
} ds5_completed_vtable;
typedef struct ds5_event_vtable {
    HRESULT (STDMETHODCALLTYPE *query)(ds5_handler *self, REFIID iid, void **object);
    ULONG (STDMETHODCALLTYPE *add)(ds5_handler *self);
    ULONG (STDMETHODCALLTYPE *release)(ds5_handler *self);
    HRESULT (STDMETHODCALLTYPE *invoke)(ds5_handler *self, void *sender, void *args);
} ds5_event_vtable;
static const ds5_completed_vtable completed_vtable = {handler_query, handler_add, handler_release, handler_completed};
static const ds5_event_vtable event_vtable = {handler_query, handler_add, handler_release, handler_event};

static ds5_handler *handler_create(int kind, const IID *iid, ds5_web *web) {
    ds5_handler *self = calloc(1, sizeof *self);
    if (!self) return NULL;
    self->vtable = kind <= KIND_SCRIPT ? (const void *)&completed_vtable : (const void *)&event_vtable;
    self->references = 1;
    self->iid = iid;
    self->kind = kind;
    self->web = web;
    if (web) InterlockedIncrement(&web->references);
    return self;
}

// An app's window, not a browser: no menu, no page zoom, no F5 or Ctrl+P, no status text, no developer tools.
static void settle(ds5_web *web) {
    ICoreWebView2Settings *settings = NULL;
    ICoreWebView2Settings3 *settings3 = NULL;
    if (FAILED(ICoreWebView2_get_Settings(web->view, &settings))) return;
    ICoreWebView2Settings_put_AreDefaultContextMenusEnabled(settings, FALSE);
    ICoreWebView2Settings_put_AreDevToolsEnabled(settings, FALSE);
    ICoreWebView2Settings_put_IsStatusBarEnabled(settings, FALSE);
    ICoreWebView2Settings_put_IsZoomControlEnabled(settings, FALSE);
    ICoreWebView2Settings_put_IsBuiltInErrorPageEnabled(settings, FALSE);
    if (SUCCEEDED(ICoreWebView2Settings_QueryInterface(settings, &IID_ICoreWebView2Settings3, (void **)&settings3))) {
        ICoreWebView2Settings3_put_AreBrowserAcceleratorKeysEnabled(settings3, FALSE);
        ICoreWebView2Settings3_Release(settings3);
    }
    ICoreWebView2Settings_Release(settings);
}

// One callback object per event; WebView2 keeps it alive, and it keeps the view's record alive.
static HRESULT subscribe(ds5_web *web) {
    EventRegistrationToken token;
    HRESULT result = S_OK;
    ds5_handler *handler;
#define SUBSCRIBE(kind, type, add) \
    if (SUCCEEDED(result)) { \
        handler = handler_create(kind, &IID_##type, web); \
        result = handler ? add : E_OUTOFMEMORY; \
        if (handler) handler_release(handler); \
    }
    SUBSCRIBE(KIND_MESSAGE, ICoreWebView2WebMessageReceivedEventHandler,
        ICoreWebView2_add_WebMessageReceived(web->view, (ICoreWebView2WebMessageReceivedEventHandler *)handler, &token))
    SUBSCRIBE(KIND_NAVIGATED, ICoreWebView2NavigationCompletedEventHandler,
        ICoreWebView2_add_NavigationCompleted(web->view, (ICoreWebView2NavigationCompletedEventHandler *)handler, &token))
    SUBSCRIBE(KIND_RESOURCE, ICoreWebView2WebResourceRequestedEventHandler,
        ICoreWebView2_add_WebResourceRequested(web->view, (ICoreWebView2WebResourceRequestedEventHandler *)handler, &token))
    SUBSCRIBE(KIND_FAILED, ICoreWebView2ProcessFailedEventHandler,
        ICoreWebView2_add_ProcessFailed(web->view, (ICoreWebView2ProcessFailedEventHandler *)handler, &token))
    SUBSCRIBE(KIND_STARTING, ICoreWebView2NavigationStartingEventHandler,
        ICoreWebView2_add_NavigationStarting(web->view, (ICoreWebView2NavigationStartingEventHandler *)handler, &token))
    SUBSCRIBE(KIND_WINDOW, ICoreWebView2NewWindowRequestedEventHandler,
        ICoreWebView2_add_NewWindowRequested(web->view, (ICoreWebView2NewWindowRequestedEventHandler *)handler, &token))
    SUBSCRIBE(KIND_PERMISSION, ICoreWebView2PermissionRequestedEventHandler,
        ICoreWebView2_add_PermissionRequested(web->view, (ICoreWebView2PermissionRequestedEventHandler *)handler, &token))
#undef SUBSCRIBE
    return result;
}

// ---- environment

int32_t ds5_web_environment_open(
    const wchar_t *userDataFolder, const wchar_t *scheme, const wchar_t *origin, const wchar_t *arguments, const wchar_t *language,
    void *context, void (*done)(void *context, int32_t result, void *environment)) {
    ds5_options *options = options_create(scheme, origin, arguments, language);
    ds5_handler *handler = handler_create(KIND_ENVIRONMENT, &IID_ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, NULL);
    HRESULT result = E_OUTOFMEMORY;
    if (options && handler) {
        handler->context = context;
        handler->done = (void *)done;
        result = CreateCoreWebView2EnvironmentWithOptions(
            NULL, userDataFolder, (ICoreWebView2EnvironmentOptions *)options,
            (ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *)handler);
    }
    if (handler) handler_release(handler);
    if (options) options_release(options);
    return result;
}

void ds5_web_environment_close(void *environment) {
    if (environment) ICoreWebView2Environment_Release((ICoreWebView2Environment *)environment);
}

// ---- view

int32_t ds5_web_open(void *environment, void *window, const ds5_web_events *events, void **opened) {
    *opened = NULL;
    ds5_web *web = calloc(1, sizeof *web);
    if (!web) return E_OUTOFMEMORY;
    web->references = 1;
    web->events = *events;
    web->window = window;
    web->environment = environment;
    ICoreWebView2Environment_AddRef(web->environment);
    HRESULT result = E_OUTOFMEMORY;
    ds5_handler *handler = handler_create(KIND_CONTROLLER, &IID_ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, web);
    ICoreWebView2Environment10 *environment10 = NULL;
    ICoreWebView2ControllerOptions *options = NULL;
    if (handler) result = ICoreWebView2Environment_QueryInterface(web->environment, &IID_ICoreWebView2Environment10, (void **)&environment10);
    if (SUCCEEDED(result)) result = ICoreWebView2Environment10_CreateCoreWebView2ControllerOptions(environment10, &options);
    // Nothing the page stores outlives it, as on macOS.
    if (SUCCEEDED(result)) result = ICoreWebView2ControllerOptions_put_IsInPrivateModeEnabled(options, TRUE);
    if (SUCCEEDED(result)) {
        result = ICoreWebView2Environment10_CreateCoreWebView2ControllerWithOptions(
            environment10, web->window, options, (ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *)handler);
    }
    if (options) ICoreWebView2ControllerOptions_Release(options);
    if (environment10) ICoreWebView2Environment10_Release(environment10);
    if (handler) handler_release(handler);
    if (FAILED(result)) {
        ds5_web_close(web);
        return result;
    }
    *opened = web;
    return result;
}

void ds5_web_close(void *opened) {
    ds5_web *web = opened;
    if (!web || web->closed) return;
    web->closed = 1;
    if (web->controller) ICoreWebView2Controller_Close(web->controller);
    if (web->view) ICoreWebView2_Release(web->view);
    if (web->controller) ICoreWebView2Controller_Release(web->controller);
    if (web->environment) ICoreWebView2Environment_Release(web->environment);
    web->view = NULL;
    web->controller = NULL;
    web_release(web);
}

#define VIEW(web) (((ds5_web *)(web))->view)
#define CONTROLLER(web) (((ds5_web *)(web))->controller)
#define READY(web, member) if (!(web) || ((ds5_web *)(web))->closed || !((ds5_web *)(web))->member) return E_NOT_VALID_STATE

int32_t ds5_web_set_bounds(void *web, int32_t left, int32_t top, int32_t right, int32_t bottom) {
    READY(web, controller);
    RECT bounds = {left, top, right, bottom};
    return ICoreWebView2Controller_put_Bounds(CONTROLLER(web), bounds);
}

int32_t ds5_web_set_visible(void *web, int32_t visible) {
    READY(web, controller);
    return ICoreWebView2Controller_put_IsVisible(CONTROLLER(web), visible ? TRUE : FALSE);
}

int32_t ds5_web_set_background(void *web, uint8_t alpha, uint8_t red, uint8_t green, uint8_t blue) {
    READY(web, controller);
    ICoreWebView2Controller2 *controller2 = NULL;
    HRESULT result = ICoreWebView2Controller_QueryInterface(CONTROLLER(web), &IID_ICoreWebView2Controller2, (void **)&controller2);
    if (FAILED(result)) return result;
    COREWEBVIEW2_COLOR colour = {alpha, red, green, blue};
    result = ICoreWebView2Controller2_put_DefaultBackgroundColor(controller2, colour);
    ICoreWebView2Controller2_Release(controller2);
    return result;
}

int32_t ds5_web_set_scale(void *web, double scale) {
    READY(web, controller);
    ICoreWebView2Controller3 *controller3 = NULL;
    HRESULT result = ICoreWebView2Controller_QueryInterface(CONTROLLER(web), &IID_ICoreWebView2Controller3, (void **)&controller3);
    if (FAILED(result)) return result;
    result = ICoreWebView2Controller3_put_ShouldDetectMonitorScaleChanges(controller3, FALSE);
    if (SUCCEEDED(result)) result = ICoreWebView2Controller3_put_RasterizationScale(controller3, scale);
    ICoreWebView2Controller3_Release(controller3);
    return result;
}

int32_t ds5_web_parent_moved(void *web) {
    READY(web, controller);
    return ICoreWebView2Controller_NotifyParentWindowPositionChanged(CONTROLLER(web));
}

int32_t ds5_web_take_focus(void *web) {
    READY(web, controller);
    return ICoreWebView2Controller_MoveFocus(CONTROLLER(web), COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
}

int32_t ds5_web_add_filter(void *web, const wchar_t *uriPattern) {
    READY(web, view);
    return ICoreWebView2_AddWebResourceRequestedFilter(VIEW(web), uriPattern, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
}

int32_t ds5_web_respond(
    void *opened, void *request, const uint8_t *bytes, uint32_t count, int32_t status, const wchar_t *reason,
    const wchar_t *headers) {
    ds5_web *web = opened;
    if (!web || web->closed || !request) return E_NOT_VALID_STATE;
    IStream *content = count ? SHCreateMemStream(bytes, count) : NULL;      // copies the bytes
    if (count && !content) return E_OUTOFMEMORY;
    ICoreWebView2WebResourceResponse *response = NULL;
    HRESULT result = ICoreWebView2Environment_CreateWebResourceResponse(web->environment, content, status, reason, headers, &response);
    if (SUCCEEDED(result)) {
        result = ICoreWebView2WebResourceRequestedEventArgs_put_Response((ICoreWebView2WebResourceRequestedEventArgs *)request, response);
    }
    if (response) ICoreWebView2WebResourceResponse_Release(response);
    if (content) content->lpVtbl->Release(content);
    if (SUCCEEDED(result)) web->answered = 1;
    return result;
}

int32_t ds5_web_add_startup_script(void *web, const wchar_t *script) {
    READY(web, view);
    return ICoreWebView2_AddScriptToExecuteOnDocumentCreated(VIEW(web), script, NULL);
}

int32_t ds5_web_navigate(void *web, const wchar_t *uri) {
    READY(web, view);
    return ICoreWebView2_Navigate(VIEW(web), uri);
}

int32_t ds5_web_opening_end(void *opened, void *web) {
    ds5_opening *opening = opened;
    ds5_web *view = web;
    HRESULT result = S_OK;
    if (view) result = view->closed || !view->view ? E_NOT_VALID_STATE : ICoreWebView2NewWindowRequestedEventArgs_put_NewWindow(opening->args, view->view);
    ICoreWebView2Deferral_Complete(opening->deferral);
    ICoreWebView2Deferral_Release(opening->deferral);
    ICoreWebView2NewWindowRequestedEventArgs_Release(opening->args);
    free(opening);
    return result;
}

int32_t ds5_web_execute(
    void *web, const wchar_t *script, void *context, void (*done)(void *context, int32_t result, const wchar_t *json)) {
    READY(web, view);
    if (!done) return ICoreWebView2_ExecuteScript(VIEW(web), script, NULL);
    ds5_handler *handler = handler_create(KIND_SCRIPT, &IID_ICoreWebView2ExecuteScriptCompletedHandler, web);
    if (!handler) return E_OUTOFMEMORY;
    handler->context = context;
    handler->done = (void *)done;
    HRESULT result = ICoreWebView2_ExecuteScript(VIEW(web), script, (ICoreWebView2ExecuteScriptCompletedHandler *)handler);
    handler_release(handler);
    return result;
}
