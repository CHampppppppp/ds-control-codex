// WebView2 for Swift (XP-207; first written and measured in prototype C).
//
// WebView2 is COM with callback objects: its header is not in the WinSDK module and Swift cannot implement a COM
// interface. One function per WebView2 call; the only logic here is what COM itself needs.
//
// Everything is called on the thread that owns the window, and every callback arrives there, out of its message loop.
// Results are HRESULTs. Text is UTF-16; text given to a callback is only valid during the call.
#ifndef CWINWEB_H
#define CWINWEB_H

#include <stdint.h>
#include <wchar.h>

// ---- environment: one browser process tree, shared by all the views made from it

/// `userDataFolder`: where the browser keeps its files. `scheme`: a custom scheme to register ("dscontrol"), as a secure
/// one with a host; `origin`: the origin that may request it from script. `arguments`: extra browser switches, or NULL.
/// `language`: what pages see as preferred ("zh-CN"), or NULL for the system's. `done` is called later, with NULL when it failed.
int32_t ds5_web_environment_open(
    const wchar_t *userDataFolder, const wchar_t *scheme, const wchar_t *origin, const wchar_t *arguments, const wchar_t *language,
    void *context, void (*done)(void *context, int32_t result, void *environment));
void ds5_web_environment_close(void *environment);

// ---- view

typedef struct ds5_web_events {
    void *context;
    /// The view exists (result >= 0) or could not be made. Configure it and navigate from here.
    void (*created)(void *context, int32_t result);
    /// The page's own document (not a frame in it) called chrome.webview.postMessage: the message as JSON text.
    void (*message)(void *context, const wchar_t *json);
    /// The document handed over a file the user dropped on it (postMessageWithAdditionalObjects; `message` is not called
    /// for it). One call per file, `first` for the first of them.
    void (*file)(void *context, const wchar_t *path, int32_t first);
    /// The page wants to go to `uri`; 0 refuses.
    int32_t (*starting)(void *context, const wchar_t *uri, int32_t reload);
    /// A navigation ended. `status` is COREWEBVIEW2_WEB_ERROR_STATUS, 0 when it succeeded.
    void (*navigated)(void *context, int32_t success, int32_t status);
    /// A request that matches a filter. Answer it inside the call with ds5_web_respond; one that is not answered gets 404.
    void (*resource)(void *context, const wchar_t *uri, void *request);
    /// A process of the view ended on its own. `kind` is COREWEBVIEW2_PROCESS_FAILED_KIND.
    void (*failed)(void *context, int32_t kind);
    /// The page asked for a window of its own (window.open). `opening` is ended once, now or later, with
    /// ds5_web_opening_end. NULL here: always refused.
    void (*opening)(void *context, const wchar_t *uri, void *opening);
} ds5_web_events;

/// Starts making a view, a child window of `window`. `events.created` is called later; the view is returned at once, so
/// that it can be closed before that. Nothing the page stores outlives the view.
int32_t ds5_web_open(void *environment, void *window, const ds5_web_events *events, void **web);
/// No callback arrives after this returns.
void ds5_web_close(void *web);

int32_t ds5_web_set_bounds(void *web, int32_t left, int32_t top, int32_t right, int32_t bottom);
/// To be told whenever the window is shown or hidden: a page that thinks it is hidden gets no keys.
int32_t ds5_web_set_visible(void *web, int32_t visible);
/// The colour behind the page. Alpha is 255 or 0; with 0, what is behind the view shows where the page paints nothing.
int32_t ds5_web_set_background(void *web, uint8_t alpha, uint8_t red, uint8_t green, uint8_t blue);
/// How many pixels a point of the page has, in place of the screen's own.
int32_t ds5_web_set_scale(void *web, double scale);
int32_t ds5_web_parent_moved(void *web);
int32_t ds5_web_take_focus(void *web);

/// Requests whose address matches the pattern (`*` and `?` wildcards) come to `events.resource`.
int32_t ds5_web_add_filter(void *web, const wchar_t *uriPattern);
/// `headers`: "Name: value" lines separated by "\r\n", or NULL.
int32_t ds5_web_respond(
    void *web, void *request, const uint8_t *bytes, uint32_t count, int32_t status, const wchar_t *reason,
    const wchar_t *headers);
/// A script that runs in every document of the view before the document's own scripts.
int32_t ds5_web_add_startup_script(void *web, const wchar_t *script);
int32_t ds5_web_navigate(void *web, const wchar_t *uri);
/// `web` becomes the window the page asked for, and goes where the page sent it: a view that has gone nowhere yet, from the
/// same environment, its settings, scripts and filters already made. The two pages reach each other and share one process.
/// NULL: refused.
int32_t ds5_web_opening_end(void *opening, void *web);
/// Runs the script. `done` may be NULL; it gets what the script evaluated to, as JSON text. It is not called when the
/// view is closed first.
int32_t ds5_web_execute(
    void *web, const wchar_t *script, void *context, void (*done)(void *context, int32_t result, const wchar_t *json));

#endif
