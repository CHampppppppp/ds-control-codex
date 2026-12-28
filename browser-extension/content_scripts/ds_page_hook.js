// DS Control (PICK-AGENT): lightweight Main-World listener tracker for custom interactive elements.
//
// Frameworks or hand-written scripts sometimes attach `click` / `pointerdown` / `mousedown` handlers directly via
// `addEventListener` on plain `<div>` or `<span>` nodes without ARIA roles or `cursor: pointer`. Content scripts run
// in Chrome's Isolated World and cannot see those listeners, so this Main-World hook records the targets (weakly).
//
// PICK-EGO: it never writes to the page. When DS Control lists elements it sends `__ds_control_list_listeners__`
// on `window`; the hook answers at once with `__ds_control_listeners__`, whose `detail` is a JSON string of paths.
// A path is a list of indexes into `root.querySelectorAll("*")`, starting at the document and stepping into each
// element's shadow root (open or closed) after every index but the last. Both worlds read the same unchanged DOM in
// the same turn, so the indexes match (the reader is ds_gamepad.js's `pageListeners`).

(() => {
  if (globalThis.__dsControlPageHookInstalled) return;
  globalThis.__dsControlPageHookInstalled = true;

  const listenedElements = new WeakMap();
  const shadowRoots = new WeakMap();
  const interactiveTypes = new Set(["click", "mousedown", "pointerdown", "mouseup"]);
  const nativeInteractiveTags = new Set(["a", "button", "input", "select", "textarea", "summary"]);

  const listenerKey = (type, options) => {
    const capture = typeof options === "boolean" ? options : Boolean(options && options.capture);
    return `${type}:${capture ? "1" : "0"}`;
  };
  const tracked = (target, type, listener) =>
    listener && typeof type === "string" && interactiveTypes.has(type) && target instanceof Element;

  const origAddEventListener = EventTarget.prototype.addEventListener;
  EventTarget.prototype.addEventListener = function addEventListener(type, listener, options) {
    if (tracked(this, type, listener) && this.localName !== "html" && this.localName !== "body") {
      let byKey = listenedElements.get(this);
      if (!byKey) {
        byKey = new Map();
        listenedElements.set(this, byKey);
      }
      const key = listenerKey(type, options);
      if (!byKey.has(key)) byKey.set(key, new Set());
      byKey.get(key).add(listener);
    }
    return origAddEventListener.call(this, type, listener, options);
  };

  const origRemoveEventListener = EventTarget.prototype.removeEventListener;
  EventTarget.prototype.removeEventListener = function removeEventListener(type, listener, options) {
    const byKey = tracked(this, type, listener) ? listenedElements.get(this) : null;
    if (byKey) {
      const key = listenerKey(type, options);
      const set = byKey.get(key);
      if (set) {
        set.delete(listener);
        if (set.size === 0) byKey.delete(key);
      }
      if (byKey.size === 0) listenedElements.delete(this);
    }
    return origRemoveEventListener.call(this, type, listener, options);
  };

  if (typeof Element !== "undefined" && Element.prototype.attachShadow) {
    const origAttachShadow = Element.prototype.attachShadow;
    Element.prototype.attachShadow = function attachShadow(init) {
      const root = origAttachShadow.call(this, init);
      if (root) shadowRoots.set(this, root);
      return root;
    };
  }

  // Paths of listened, non-native, role-less elements near the viewport (the same filter as before).
  const listenedPaths = (root, prefix, vh, out) => {
    const nodes = root.querySelectorAll("*");
    for (let i = 0; i < nodes.length; i += 1) {
      const el = nodes[i];
      if (listenedElements.has(el) && !nativeInteractiveTags.has(el.localName || "") && !el.hasAttribute("role")) {
        const rect = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
        const bottom = rect ? (typeof rect.bottom === "number" ? rect.bottom : rect.top + rect.height) : 0;
        if (!rect || (rect.width > 0 && rect.height > 0 && bottom >= -200 && rect.top <= vh + 200)) out.push([...prefix, i]);
      }
      const sr = el.shadowRoot || shadowRoots.get(el);
      if (sr) listenedPaths(sr, [...prefix, i], vh, out);
    }
    return out;
  };

  globalThis.addEventListener("__ds_control_list_listeners__", () => {
    const vh = typeof globalThis.innerHeight === "number" && globalThis.innerHeight > 0 ? globalThis.innerHeight : 1200;
    const paths = document.documentElement ? listenedPaths(document, [], vh, []) : [];
    globalThis.dispatchEvent(new CustomEvent("__ds_control_listeners__", { detail: JSON.stringify(paths) }));
  });
})();
