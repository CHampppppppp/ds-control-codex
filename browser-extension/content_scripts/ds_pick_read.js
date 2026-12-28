// DS Control (PICK-EGO): reading the page for pick. Not part of upstream Vimium.
//
// Everything here only looks. It never scrolls, moves focus, sends events, or writes attributes or values
// (structure rule "read-mutates" in Tests/DSConfigTests/PickStructureTests.swift; tests/ds_pick_read.test.js runs
// every read command and checks the page is unchanged). Writing is ds_pick_perform.js, drawing ds_pick_overlay.js,
// routing and the session ds_gamepad.js.
//
// No site or component-library rules: what counts as hidden, a popup or a scroll box comes from HTML, WAI-ARIA and
// CSSOM only.

const DsPickRead = {
  // Open popups, by standard semantics only. Shared by the element list (popup items first) and page.read (panels
  // first).
  popupSelector: 'dialog[open], [role="dialog"], [role="alertdialog"], [role="menu"], [role="listbox"], ' +
    '[role="tooltip"], [aria-modal="true"]',
  // Input types that hold no typed text.
  nonTextInputTypes: new Set(["checkbox", "radio", "button", "submit", "reset", "image", "color", "file", "hidden"]),

  create({
    win = globalThis.window,
    doc = globalThis.document,
    core = globalThis.DsGamepadCore,
    collect = () => globalThis.LocalHints.getLocalHints(false, { passive: true }),
    isSelectable = (element) => globalThis.DomUtils.isSelectable(element),
    isScrollable = (element, direction) => globalThis.DomUtils.isScrollableByLayout(element, direction),
    // Elements the page gave a click-like listener (see ds_page_hook.js); a Set.
    listened = () => new Set(),
    openOrClosedShadowRoot = (element) => {
      try {
        return element.shadowRoot || globalThis.chrome?.dom?.openOrClosedShadowRoot?.(element) || null;
      } catch (error) {
        // chrome.dom refuses some element types; only their open root is readable then.
        return element.shadowRoot || null;
      }
    },
  } = {}) {
    const popupSelector = DsPickRead.popupSelector +
      (win.CSS?.supports?.("selector(:popover-open)") ? ", :popover-open" : "");
    const nonText = DsPickRead.nonTextInputTypes;
    let nextNodeId = 1;
    let nodeIds = new WeakMap();
    let lastMutationAt = 0;

    const cleanText = (raw) => String(raw ?? "").replace(/[​-‍﻿]/g, "").replace(/\s+/g, " ").trim();
    const clip = (text, max) => (text.length > max ? `${text.slice(0, max - 1)}…` : text);
    const inputType = (el) => (el.getAttribute?.("type") || "text").toLowerCase();
    const rectOf = (el) => (el?.getBoundingClientRect ? el.getBoundingClientRect() : { left: 0, top: 0, width: 16, height: 16 });
    const isOurs = (el) => Boolean(el?.hasAttribute?.("data-ds-gamepad"));
    const roleOf = (el) => (el.getAttribute?.("role") || "").trim().toLowerCase();
    const parentOf = (node) => node.parentElement || node.getRootNode?.()?.host || null;

    const nodeIdOf = (element) => {
      if (!element || typeof element !== "object") return undefined;
      if (!nodeIds.has(element)) nodeIds.set(element, nextNodeId++);
      return nodeIds.get(element);
    };

    const ObserveCtor = win.MutationObserver || globalThis.MutationObserver;
    if (ObserveCtor && doc.documentElement) {
      new ObserveCtor((records) => {
        if (records.some((rec) => !(rec.target?.nodeType === 1 && (isOurs(rec.target) || rec.target.closest?.("[data-ds-gamepad]"))))) {
          lastMutationAt = Date.now();
        }
      }).observe(doc.documentElement, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ["aria-expanded", "aria-selected", "aria-checked", "open", "hidden", "disabled", "class"],
      });
    }
    const domBusy = () => Boolean((doc.readyState && doc.readyState !== "complete") ||
      (lastMutationAt > 0 && Date.now() - lastMutationAt < 180));

    // MARK: visibility

    const styleOf = (el) => (el?.nodeType === 1 && typeof win.getComputedStyle === "function" ? win.getComputedStyle(el) : null);

    // Hidden by markup or style: `hidden`, `inert`, `aria-hidden`, display:none, visibility hidden / collapse, and
    // (unless `transparent` is false) opacity 0. The element itself only; walkers stop at a hidden node.
    // `aria: false` leaves `aria-hidden` out: it hides from assistive technology, not from sight (see showsText).
    const isHidden = (el, style = styleOf(el), { transparent = true, aria = true } = {}) => {
      if (!el || el.nodeType !== 1) return false;
      if (el.hasAttribute?.("hidden") || el.hasAttribute?.("inert") || (aria && el.getAttribute?.("aria-hidden") === "true")) return true;
      if (!style) return false;
      return style.display === "none" || style.visibility === "hidden" || style.visibility === "collapse" ||
        (transparent && style.opacity === "0");
    };

    // MARK: geometry

    // `window` and `screen` (screen pixels) let DS Control pan the voice-coil cues to where the element sits on the
    // whole screen, not just across the page.
    const viewport = () => ({
      width: win.innerWidth,
      height: win.innerHeight,
      window: { left: win.screenX ?? 0, width: win.outerWidth ?? 0 },
      screen: { left: win.screen?.availLeft ?? 0, width: win.screen?.availWidth ?? 0 },
    });

    const windowFrame = () => ({
      screenX: win.screenX ?? 0,
      screenY: win.screenY ?? 0,
      outerWidth: win.outerWidth ?? 0,
      outerHeight: win.outerHeight ?? 0,
      innerWidth: win.innerWidth ?? 0,
      innerHeight: win.innerHeight ?? 0,
    });

    // The nearest box that scrolls (the element itself or an ancestor, across shadow roots), else null (the page).
    const scrollableBox = (element) => {
      for (let node = element; node && node !== doc.body && node !== doc.documentElement; node = parentOf(node)) {
        if (node.nodeType === 1 && (isScrollable(node, "y") || isScrollable(node, "x"))) return node;
      }
      return null;
    };

    const scrollInfo = () => {
      const vh = Math.max(1, Math.round(win.innerHeight || doc.documentElement?.clientHeight || 800));
      const root = doc.scrollingElement || doc.documentElement || doc.body;
      const span = (scrollY, viewportHeight, contentHeight) => ({
        scrollY, viewportHeight, contentHeight,
        moreAbove: scrollY > 4,
        moreBelow: scrollY + viewportHeight < contentHeight - 4,
      });
      const contentHeight = Math.max(vh, Math.round(Math.max(root?.scrollHeight ?? 0, doc.body?.scrollHeight ?? 0)));
      if (contentHeight <= vh + 4 && doc.querySelectorAll) {
        // The page itself does not scroll: an app shell usually scrolls one large inner box instead.
        const minArea = Math.max(1, win.innerWidth || 1000) * vh * 0.3;
        for (const el of doc.querySelectorAll("main, [role=\"main\"], div, section")) {
          const ch = el.clientHeight || 0;
          if (isOurs(el) || (el.clientWidth || 0) * ch < minArea || (el.scrollHeight || 0) <= ch + 8 || !isScrollable(el, "y")) continue;
          return span(Math.max(0, Math.round(el.scrollTop || 0)), Math.max(1, Math.round(ch)), Math.max(ch, Math.round(el.scrollHeight)));
        }
      }
      return span(Math.max(0, Math.round(win.scrollY ?? root?.scrollTop ?? 0)), vh, contentHeight);
    };

    // MARK: scroll areas

    // How much more a box holds in one direction, in its own pages (one decimal); 0 when nothing more.
    const pagesLeft = (hidden, size) => (hidden > 4 ? Math.max(0.1, Math.round((hidden / Math.max(1, size)) * 10) / 10) : 0);

    // A scroll area's name: its accessible name, else the nearest named dialog / region / landmark / group around
    // it, else a heading in or next to it (a panel's header sits beside its scrolling body). Geometry keeps the
    // heading search to boxes about as wide as the area, so a page title is not taken for a side panel's name.
    const areaLabel = (area) => {
      const own = nameOfContainer(area);
      if (own) return clip(own, 40);
      const width = rectOf(area).width;
      for (let el = area, depth = 0; el && depth < 40; el = parentOf(el), depth += 1) {
        if (el === doc.body || el === doc.documentElement) break;
        if (el !== area && (contextTags.has(el.localName || "") || contextRoles.has(roleOf(el)))) {
          const name = nameOfContainer(el);
          if (name) return clip(name, 40);
        }
        if (depth <= 4 && rectOf(el).width <= width * 1.5 + 40) {
          const heading = el.querySelector?.('h1, h2, h3, h4, h5, h6, [role="heading"]');
          const text = heading && !isHidden(heading) ? cleanText(heading.textContent) : "";
          if (text) return clip(text, 40);
        }
      }
      return "";
    };

    // One box's overflow, or null when it has no more content in any direction it scrolls.
    const areaOverflow = (el) => {
      const y = isScrollable(el, "y"), x = isScrollable(el, "x");
      if (!y && !x) return null;
      const top = Math.max(0, el.scrollTop || 0), left = Math.abs(el.scrollLeft || 0);
      const ch = el.clientHeight || 0, cw = el.clientWidth || 0;
      const more = {
        pagesAbove: y ? pagesLeft(top, ch) : 0,
        pagesBelow: y ? pagesLeft((el.scrollHeight || 0) - ch - top, ch) : 0,
        pagesLeft: x ? pagesLeft(left, cw) : 0,
        pagesRight: x ? pagesLeft((el.scrollWidth || 0) - cw - left, cw) : 0,
      };
      if (!more.pagesAbove && !more.pagesBelow && !more.pagesLeft && !more.pagesRight) return null;
      return {
        moreAbove: more.pagesAbove > 0, moreBelow: more.pagesBelow > 0, moreLeft: more.pagesLeft > 0, moreRight: more.pagesRight > 0,
        ...Object.fromEntries(Object.entries(more).filter(([, n]) => n > 0)),
      };
    };

    // The visible boxes other than the page that scroll (CSS overflow and scroll size only: isScrollableByLayout,
    // never a probe scroll) and have more content in some direction, largest visible part first, at most `max`.
    // Returns [{ element, rect (its visible part), label, moreAbove, moreBelow, moreLeft, moreRight, pages… }].
    const scrollAreas = (max = 6) => {
      const vp = viewport();
      const found = [];
      const walk = (root) => {
        for (const el of root?.children || []) {
          if (isOurs(el) || isHidden(el, styleOf(el), { transparent: false })) continue;
          const roomy = (el.scrollHeight || 0) > (el.clientHeight || 0) + 4 || (el.scrollWidth || 0) > (el.clientWidth || 0) + 4;
          const isRoot = el === doc.body || el === doc.documentElement || el === doc.scrollingElement;
          const seen = roomy && !isRoot ? core.intersect(rectOf(el), { left: 0, top: 0, width: vp.width, height: vp.height }) : null;
          const more = seen && seen.width >= 24 && seen.height >= 24 ? areaOverflow(el) : null;
          if (more && isUnobscured(el, seen, vp)) {
            found.push({ element: el, rect: { left: seen.left, top: seen.top, width: seen.width, height: seen.height }, ...more });
          }
          const sr = openOrClosedShadowRoot(el);
          if (sr) walk(sr);
          walk(el);
        }
      };
      walk(doc.documentElement);
      found.sort((a, b) => b.rect.width * b.rect.height - a.rect.width * a.rect.height);
      return found.slice(0, max).map((area) => ({ ...area, label: areaLabel(area.element) }));
    };

    // Where a node sits relative to a scroll area's visible part: the direction to scroll to see it, or null when
    // it is not inside one of `areas` or is (partly) in view.
    const hiddenInArea = (node, areas) => {
      if (!node || node.nodeType !== 1 || areas.length === 0) return null;
      let area = null;
      for (let n = parentOf(node); n && !area; n = parentOf(n)) area = areas.find((a) => a.element === n) ?? null;
      if (!area) return null;
      const r = rectOf(node);
      if (r.width <= 0 && r.height <= 0) return null;
      const v = area.rect;
      const direction = r.top >= v.top + v.height ? "down" : r.top + r.height <= v.top ? "up"
        : r.left >= v.left + v.width ? "right" : r.left + r.width <= v.left ? "left" : null;
      return direction ? { area, direction } : null;
    };

    const deepActiveElement = () => {
      let el = doc.activeElement;
      for (let guard = 0; el && guard < 8; guard += 1) {
        const sr = openOrClosedShadowRoot(el);
        if (!sr?.activeElement || sr.activeElement === el) break;
        el = sr.activeElement;
      }
      return el;
    };

    const deepElementFromPoint = (x, y) => {
      let hit = doc.elementFromPoint(x, y);
      for (let guard = 0; hit && guard < 8; guard += 1) {
        const sr = openOrClosedShadowRoot(hit);
        const inner = typeof sr?.elementFromPoint === "function" ? sr.elementFromPoint(x, y) : null;
        if (!inner || inner === hit) break;
        hit = inner;
      }
      return hit;
    };

    // `node` is `ancestor` or inside it, across shadow roots.
    const composedContains = (ancestor, node) => {
      for (let n = node; n; n = parentOf(n)) if (n === ancestor) return true;
      return false;
    };
    // A click at a point that hits `hit` reaches `element`: the element, something inside it, or one of its labels.
    const hitReaches = (element, hit) => composedContains(element, hit) ||
      Array.from(element.labels || []).some((label) => composedContains(label, hit));

    // Not fully covered: some of the centre and four inset corners hits the element (or an ancestor that passes
    // the click on). Points outside the viewport are not tested.
    const isUnobscured = (element, rect, vp) => {
      if (typeof doc.elementFromPoint !== "function") return true;
      const padX = Math.min(6, rect.width / 4);
      const padY = Math.min(6, rect.height / 4);
      const points = [
        [rect.left + rect.width / 2, rect.top + rect.height / 2],
        [rect.left + padX, rect.top + padY], [rect.left + rect.width - padX, rect.top + padY],
        [rect.left + padX, rect.top + rect.height - padY], [rect.left + rect.width - padX, rect.top + rect.height - padY],
      ].filter(([x, y]) => x >= 0 && y >= 0 && x < vp.width && y < vp.height);
      if (points.length === 0) return true;
      return points.some(([x, y]) => {
        const hit = deepElementFromPoint(Math.max(1, Math.min(vp.width - 2, x)), Math.max(1, Math.min(vp.height - 2, y)));
        return !hit || hitReaches(element, hit) || composedContains(hit, element);
      });
    };

    // A few words naming a node, for a refusal ("obscured by …").
    const describeNode = (el) => {
      if (!el || el.nodeType !== 1) return "";
      const tag = el.localName || "element";
      const id = el.id ? `#${el.id}` : "";
      const cls = typeof el.className === "string" && el.className.trim() ? `.${el.className.trim().split(/\s+/)[0]}` : "";
      const role = roleOf(el) ? ` [role=${roleOf(el)}]` : "";
      const label = clip(cleanText(core.describe(el)), 40);
      return `${tag}${id}${cls}${role}${label ? ` "${label}"` : ""}`;
    };

    // D1: the single actionability check before a real click. No waiting, no retry. Visible, enabled, not inert,
    // on screen, and the centre of its visible part hits it. Returns { ok:true, realClick:{x,y} (screen),
    // viewportPoint:{x,y} } or { ok:false, error, by? }.
    const locate = (element) => {
      if (!element || element.isConnected === false) return { ok: false, error: "stale-id" };
      const style = styleOf(element);
      const rect = rectOf(element);
      if (!rect || rect.width <= 0 || rect.height <= 0 || isHidden(element, style, { transparent: false })) {
        return { ok: false, error: "hidden" };
      }
      if (element.disabled === true || element.matches?.(":disabled") || element.getAttribute?.("aria-disabled") === "true") {
        return { ok: false, error: "disabled" };
      }
      for (let n = element; n; n = parentOf(n)) {
        if (n.hasAttribute?.("inert")) return { ok: false, error: "inert", by: describeNode(n) };
      }
      const vp = viewport();
      const seen = core.intersect(rect, { left: 0, top: 0, width: vp.width, height: vp.height });
      if (!seen) return { ok: false, error: "offscreen" };
      const point = { x: Math.round(seen.left + seen.width / 2), y: Math.round(seen.top + seen.height / 2) };
      if (typeof doc.elementFromPoint !== "function") return { ok: false, error: "hit-test-unavailable" };
      const hit = deepElementFromPoint(point.x, point.y);
      if (!hit || !hitReaches(element, hit)) return { ok: false, error: "obscured", by: hit ? describeNode(hit) : "nothing" };
      return { ok: true, realClick: core.screenPoint(point, windowFrame()), viewportPoint: point };
    };

    // MARK: values

    const isEditable = (element) => {
      if (!element) return false;
      if (element.localName === "select" || element.localName === "textarea" || element.isContentEditable) return true;
      if (element.localName === "input") return !nonText.has(inputType(element));
      return Boolean(isSelectable(element));
    };

    // What a field holds as text: input / textarea value, the selected option's text, contenteditable text; null for
    // anything else. `mask` turns a non-empty password into "••••".
    const fieldText = (el, { mask = true } = {}) => {
      if (!el) return null;
      const tag = el.localName || "";
      if (tag === "input") {
        const type = inputType(el);
        if (type === "password" && mask) return String(el.value ?? "").length > 0 ? "••••" : null;
        return nonText.has(type) ? null : String(el.value ?? "");
      }
      if (tag === "textarea") return String(el.value ?? "");
      if (tag === "select") {
        const opt = el.options?.[el.selectedIndex];
        return String(opt?.textContent || el.value || "").trim();
      }
      if (el.isContentEditable) return String(el.textContent ?? "");
      return null;
    };

    const valuePreviewOf = (element) => {
      const raw = fieldText(element) ?? (core.kindOf(element) === "select" ? element.innerText || element.textContent : null);
      const val = cleanText(raw);
      return val ? clip(val, 32) : null;
    };

    const stateOf = (element) => {
      if (!element) return null;
      if (element.localName === "input" && ["checkbox", "radio"].includes(inputType(element))) {
        return element.checked ? "checked" : "unchecked";
      }
      const checked = element.getAttribute?.("aria-checked");
      if (checked === "true") return "checked";
      if (checked === "false") return "unchecked";
      if (element.getAttribute?.("aria-selected") === "true") return "selected";
      const ariaCurrent = element.getAttribute?.("aria-current");
      return ariaCurrent && ariaCurrent !== "false" ? "selected" : null;
    };

    const skipTextTags = new Set(["script", "style", "noscript", "template", "svg", "canvas", "iframe", "head", "meta", "link"]);

    // `ariaRoot`: the root was already judged shown although `aria-hidden` (showsText); inside it the rule holds again.
    const safeVisibleText = (root, maxChars = 8000, { ariaRoot = false } = {}) => {
      const parts = [];
      let len = 0;
      const add = (t) => {
        if (!t) return;
        parts.push(t);
        len += t.length + 1;
      };
      const walk = (node) => {
        if (!node || len >= maxChars) return;
        if (node.nodeType === 3) return add(cleanText(node.nodeValue));
        if (node.nodeType !== 1 || skipTextTags.has((node.localName || "").toLowerCase()) || isOurs(node)) return;
        if (isHidden(node, styleOf(node), { transparent: false, aria: !(ariaRoot && node === root) })) return;
        if (node.localName === "input" || node.localName === "textarea") {
          if (node.localName === "input" && ["checkbox", "radio"].includes(inputType(node))) return add(`[${stateOf(node)}]`);
          return add(cleanText(fieldText(node)));
        }
        const sr = openOrClosedShadowRoot(node);
        for (const child of sr?.childNodes || []) walk(child);
        for (const child of node.childNodes || []) walk(child);
      };
      if (root) walk(root);
      const joined = cleanText(parts.join(" "));
      return joined.length > maxChars ? `${joined.slice(0, maxChars)}…` : joined;
    };

    // The whole value (up to 8000 characters) for `pick show`; for a non-field, its visible text when longer than
    // the label.
    const fullValueOf = (element, label = "") => {
      const raw = fieldText(element);
      if (raw != null) return raw ? clip(raw, 8001) : null;
      const full = safeVisibleText(element, 8000);
      return full && full.length > Math.max(48, label.length + 4) ? full : null;
    };

    // The nearest named container around an element, by HTML and WAI-ARIA semantics only: a dialog, a labelled
    // region, group or landmark, a fieldset's legend, a table's caption. Its name tells same-named controls in
    // different places apart (two "Status" dropdowns), and it is part of an element's fingerprint. "" when none.
    const contextRoles = new Set(["dialog", "alertdialog", "region", "group", "radiogroup", "tabpanel", "navigation", "main",
      "complementary", "banner", "contentinfo", "form", "search", "toolbar", "menu", "menubar", "listbox", "tree", "grid", "table"]);
    const contextTags = new Set(["dialog", "fieldset", "nav", "main", "aside", "form", "section", "header", "footer", "table"]);
    const textOfIds = (el, ids) => {
      const root = el.getRootNode?.();
      const byId = (id) => (typeof root?.getElementById === "function" ? root.getElementById(id) : null) ?? doc.getElementById?.(id);
      return cleanText(ids.split(/\s+/).map((id) => (id && byId(id)?.textContent) || "").join(" "));
    };
    const firstChild = (el, selector) => [...(el.children || [])].find((child) => child.matches?.(selector)) ?? null;
    const nameOfContainer = (el) => {
      const aria = cleanText(el.getAttribute?.("aria-label"));
      if (aria) return aria;
      const ids = el.getAttribute?.("aria-labelledby");
      const labelled = ids ? textOfIds(el, ids) : "";
      if (labelled) return labelled;
      if (el.localName === "fieldset") return cleanText(firstChild(el, "legend")?.textContent);
      if (el.localName === "table") return cleanText(firstChild(el, "caption")?.textContent);
      if (el.localName === "dialog" || ["dialog", "alertdialog"].includes(roleOf(el))) {
        return cleanText(el.querySelector?.('h1, h2, h3, h4, h5, h6, [role="heading"]')?.textContent);
      }
      return "";
    };
    const contextOf = (element) => {
      for (let el = parentOf(element), depth = 0; el && depth < 40; el = parentOf(el), depth += 1) {
        if (el === doc.body || el === doc.documentElement) break;
        if (!contextTags.has(el.localName || "") && !contextRoles.has(roleOf(el))) continue;
        const name = nameOfContainer(el);
        if (name) return clip(name, 40);
      }
      return "";
    };

    // Fingerprints of listed elements, for carrying an id across a re-created node (ds_gamepad.js): kind, role,
    // accessible name and the nearest named container, plus the ordinal among equal ones in this list.
    // Returns [{ base, key }] in the order given.
    const fingerprintsOf = (elements) => {
      const seen = new Map();
      return elements.map((element) => {
        const base = [core.kindOf(element), roleOf(element) || element.localName || "", cleanText(core.describe(element)),
          contextOf(element)].join("\u001f");
        const ordinal = seen.get(base) ?? 0;
        seen.set(base, ordinal + 1);
        return { base, key: `${base}\u001f${ordinal}` };
      });
    };

    const itemOf = (element, rect, id) => {
      // A canvas has no text of its own: it is named by what is around it, else by what it is.
      const label = cleanText(core.describe(element)) ||
        (element.localName === "canvas" ? cleanText(contextOf(element)) || "canvas" : "");
      const preview = valuePreviewOf(element);
      const fullValue = fullValueOf(element, label);
      const state = stateOf(element);
      const nodeId = nodeIdOf(element);
      const kind = core.kindOf(element);
      // A field's surroundings (its group, dialog or region), so neighbouring dropdowns are told apart.
      const context = ["select", "input", "toggle"].includes(kind) ? contextOf(element) : "";
      return {
        id,
        ...(nodeId != null ? { nodeId } : {}),
        kind,
        label,
        rect: { left: rect.left, top: rect.top, width: rect.width, height: rect.height },
        ...(deepActiveElement() === element ? { focused: true } : {}),
        ...(isEditable(element) ? { editable: true } : {}),
        ...(element.localName === "a" && element.href ? { href: String(element.href) } : {}),
        ...(preview && preview !== label ? { valuePreview: preview } : {}),
        ...(fullValue ? { fullValue } : {}),
        ...(state ? { state } : {}),
        ...(context && context !== label ? { context } : {}),
      };
    };

    const noticesOf = () => {
      if (!doc.querySelectorAll) return [];
      const out = [];
      for (const el of doc.querySelectorAll('[role="alert"], [role="status"], [role="alertdialog"], [aria-live="assertive"]')) {
        if (out.length >= 6) break;
        if (isOurs(el) || isHidden(el)) continue;
        const rect = rectOf(el);
        if (rect.width === 0 && rect.height === 0) continue;
        const text = safeVisibleText(el, 180);
        if (text && !out.includes(text)) out.push(text);
      }
      return out;
    };

    // MARK: elements

    const interactiveRoles = new Set(["option", "menuitem", "menuitemcheckbox", "menuitemradio", "combobox", "switch",
      "tab", "treeitem", "textbox", "searchbox", "spinbutton", "slider", "checkbox", "radio", "button", "link"]);
    const containerTags = new Set(["ul", "ol", "dl", "main", "section", "article", "form", "nav", "header", "footer",
      "aside", "table", "tbody"]);
    const containerRoles = new Set(["listbox", "menu", "menubar", "group", "radiogroup", "tablist", "tree", "grid",
      "list", "region"]);
    const nativeControlTags = new Set(["button", "input", "select", "textarea", "summary"]);
    const isContainer = (el) => containerTags.has(el.localName || "") || containerRoles.has(roleOf(el));

    const isInsidePopup = (element) => {
      for (let node = element; node && node !== doc.body && node !== doc.documentElement; node = parentOf(node)) {
        if (node.matches?.(popupSelector)) return true;
      }
      return false;
    };

    // What Vimium's LocalHints misses: WAI-ARIA widget roles (including role="option" with tabindex="-1"), ARIA state,
    // elements with a page click listener, the outermost `cursor: pointer` box, what the page says can be dragged
    // (`draggable="true"`, the outermost `cursor: grab` box: what `dsctl go` `d` picks up), and native controls in
    // shadow roots.
    const grabCursors = new Set(["grab", "-webkit-grab"]);
    const discoverSupplemental = (alreadySeen, vp, styleCached) => {
      const extra = [];
      if (!doc.documentElement) return extra;
      const maxArea = Math.max(1, vp.width * vp.height * 0.42);
      const withListener = listened();
      const walk = (root, inShadow, hiddenAncestor) => {
        for (const el of root?.children || []) {
          if (isOurs(el)) continue;
          const style = styleCached(el);
          if (el.hasAttribute?.("inert") || el.hasAttribute?.("hidden") || style?.display === "none") continue;
          const ariaHidden = hiddenAncestor || el.getAttribute?.("aria-hidden") === "true";
          const sr = openOrClosedShadowRoot(el);
          if (!ariaHidden && !isHidden(el, style) && el.getAttribute?.("aria-disabled") !== "true" && !el.disabled &&
            style?.pointerEvents !== "none" && !alreadySeen.has(el)) {
            const tag = el.localName || "";
            const role = roleOf(el);
            const hasRole = interactiveRoles.has(role);
            const hasAriaState = el.hasAttribute?.("aria-selected") || el.hasAttribute?.("aria-checked") ||
              el.hasAttribute?.("aria-pressed") || (el.hasAttribute?.("aria-expanded") && !isContainer(el));
            const hasListener = withListener.has(el) && !isContainer(el);
            const parent = parentOf(el);
            const boundaryPointer = style?.cursor === "pointer" && (parent ? styleCached(parent)?.cursor : "") !== "pointer" &&
              !isContainer(el);
            const drags = !isContainer(el) && (el.getAttribute?.("draggable") === "true" ||
              (grabCursors.has(style?.cursor) && !(parent && grabCursors.has(styleCached(parent)?.cursor))));
            const shadowNative = inShadow && ((tag === "a" && el.hasAttribute?.("href")) || nativeControlTags.has(tag) || el.isContentEditable);
            if (hasRole || hasAriaState || hasListener || boundaryPointer || drags || shadowNative) {
              const rect = rectOf(el);
              if (rect.width >= 6 && rect.height >= 6 && core.visible(rect, vp) &&
                (hasRole || shadowNative || rect.width * rect.height <= maxArea)) {
                extra.push({ element: el, rect });
              }
            }
          }
          if (sr) walk(sr, true, ariaHidden);
          walk(el, inShadow, ariaHidden);
        }
      };
      walk(doc.documentElement, false, false);
      return extra;
    };

    // Every pickable element on screen, in pick order: [{ element, rect }]. Vimium's LocalHints (one entry per
    // element), the supplemental ones, and the focused field; then drop what is covered or does not take pointer
    // input, let outer containers give way to the controls inside them (one area cap for all), drop inner wrappers
    // of a control, and put items inside an open popup first.
    const gather = () => {
      const vp = viewport();
      const styles = new Map();
      const styleCached = (el) => {
        if (!styles.has(el)) styles.set(el, styleOf(el));
        return styles.get(el);
      };
      const seen = new Set();
      const raw = [];
      const add = (element, rect) => {
        if (!element || seen.has(element)) return;
        seen.add(element);
        raw.push({ element, rect });
      };
      for (const hint of collect() || []) add(hint.element, hint.element?.getBoundingClientRect ? rectOf(hint.element) : hint.rect);
      for (const extra of discoverSupplemental(seen, vp, styleCached)) add(extra.element, extra.rect);
      // A canvas that takes typing is listed, so it can be clicked into (its text input is not shown to anyone).
      for (const drawn of typedCanvases(vp)) add(drawn.element, drawn.rect);
      const active = doc.activeElement;
      if (active && active !== doc.body && active !== doc.documentElement && isEditable(active)) add(active, rectOf(active));

      const maxArea = vp.width * vp.height * 0.42;
      const visible = raw.filter(({ element, rect }) => element === active || (
        rect && rect.width > 0 && rect.height > 0 && styleCached(element)?.pointerEvents !== "none" &&
        !(core.visible(rect, vp) && !isUnobscured(element, rect, vp))));
      const candidates = new Set(visible.map((r) => r.element));
      const kept = visible.filter(({ element, rect }) => {
        if (element === active) return true;
        const kind = core.kindOf(element);
        if ((isContainer(element) || element.localName === "div") && (kind === "other" || containerRoles.has(roleOf(element)))) {
          for (const other of candidates) if (other !== element && element.contains?.(other)) return false;
          if (kind === "other" && rect.width * rect.height > maxArea) return false;
        }
        if (kind === "other") {
          let p = element.parentElement;
          for (let depth = 0; p && depth < 3; depth += 1, p = p.parentElement) {
            if (candidates.has(p) && core.kindOf(p) !== "other") return false;
          }
        }
        return true;
      });
      const inPopup = kept.filter((r) => isInsidePopup(r.element));
      return inPopup.length > 0 ? [...inPopup, ...kept.filter((r) => !inPopup.includes(r))] : kept;
    };

    // MARK: text a person sees that markup hides or a canvas draws

    // `aria-hidden` hides a node from assistive technology, not from sight. A box of it that shows text over a real
    // area (a terminal's rows, a code editor's lines) is what the person reads, so page.read reads it; a small one (an
    // icon's ligature, a decorative glyph) stays out. Geometry and text only.
    const shownText = new WeakMap();
    const showsText = (el) => {
      if (!shownText.has(el)) {
        const r = rectOf(el);
        const big = r.width >= 160 && r.height >= 32;
        shownText.set(el, big && String(el.textContent ?? "").replace(/\s+/g, "").length >= 4);
      }
      return shownText.get(el);
    };

    // Canvases that take typing: a large visible `<canvas>` with a text-entry element (textarea, text input,
    // contenteditable) in the same box a few levels up. That is how a page draws a terminal or an editor itself: its
    // text is in no node, so it cannot be read here. One per box (layers are stacked): [{ element, rect }], the layer
    // on top when it can be told.
    const typedCanvases = (vp = viewport()) => {
      if (!doc.querySelectorAll) return [];
      const boxes = new Map();
      const walk = (root) => {
        for (const canvas of root.querySelectorAll?.("canvas") || []) {
          if (isOurs(canvas) || isHidden(canvas, styleOf(canvas), { transparent: false })) continue;
          const rect = rectOf(canvas);
          if (rect.width < 200 || rect.height < 100 || !core.visible(rect, vp)) continue;
          let box = null;
          for (let el = parentOf(canvas), depth = 0; el && depth < 4 && !box; el = parentOf(el), depth += 1) {
            if (el === doc.body || el === doc.documentElement) break;
            if (el.querySelector?.('textarea, input:not([type]), input[type="text"], [contenteditable=""], [contenteditable="true"]')) box = el;
          }
          if (!box) continue;
          const known = boxes.get(box);
          if (!known || (!isUnobscured(known.element, known.rect, vp) && isUnobscured(canvas, rect, vp))) boxes.set(box, { element: canvas, rect });
        }
        for (const el of root.querySelectorAll?.("*") || []) {
          const sr = openOrClosedShadowRoot(el);
          if (sr) walk(sr);
        }
      };
      walk(doc);
      return [...boxes.values()];
    };

    // MARK: frames and text

    // Visible `<iframe>` / `<frame>` content boxes in this frame's viewport, for subframe geometry in ds_bridge.js.
    const framesList = () => {
      const vp = viewport();
      const frames = [];
      const walk = (root) => {
        for (const el of root?.children || []) {
          const st = styleOf(el);
          if (isOurs(el) || isHidden(el, st)) continue;
          if (el.localName === "iframe" || el.localName === "frame") {
            const r = rectOf(el);
            if (r.width >= 6 && r.height >= 6 && core.visible(r, vp)) {
              const bl = st ? (parseFloat(st.borderLeftWidth) || 0) + (parseFloat(st.paddingLeft) || 0) : 0;
              const bt = st ? (parseFloat(st.borderTopWidth) || 0) + (parseFloat(st.paddingTop) || 0) : 0;
              const cw = el.clientWidth > 0 ? el.clientWidth : Math.max(0, r.width - bl * 2);
              const ch = el.clientHeight > 0 ? el.clientHeight : Math.max(0, r.height - bt * 2);
              if (cw >= 6 && ch >= 6) {
                frames.push({
                  index: frames.length,
                  src: String(el.src || el.getAttribute?.("src") || ""),
                  name: String(el.name || el.getAttribute?.("name") || ""),
                  rect: { left: r.left + bl, top: r.top + bt, width: cw, height: ch },
                });
              }
            }
          }
          const sr = openOrClosedShadowRoot(el);
          if (sr) walk(sr);
          walk(el);
        }
      };
      walk(doc.documentElement);
      return { frames, viewport: vp };
    };

    const atomicBlockTags = new Set(["h1", "h2", "h3", "h4", "h5", "h6", "li", "tr", "dt", "dd", "p", "figcaption", "summary", "blockquote", "pre"]);
    const atomicBlockRoles = new Set(["heading", "listitem", "row", "treeitem", "option", "menuitem", "tab", "status", "alert"]);
    const blockContainerTags = new Set(["div", "section", "article", "main", "aside", "nav", "header", "footer", "ul", "ol", "dl", "table", "thead", "tbody", "tfoot", "form", "fieldset", "dialog"]);
    const fieldTags = new Set(["input", "textarea", "select"]);

    // Visible text as structured lines; open popups and dialogs first (`inPanel`). A line from the hidden part of one
    // of `areas` ([{ element, rect, id }], see scrollAreas) names it: `area` (its id) and `areaDirection` (the way to
    // scroll it to bring the line into view).
    const pageRead = ({ areas = [] } = {}) => {
      const maxLines = 400;
      const maxLineChars = 600;
      const lines = [];
      const emitted = new Set();
      const styles = new WeakMap();
      const hidden = (el) => {
        if (!el || el.nodeType !== 1) return false;
        if (skipTextTags.has((el.localName || "").toLowerCase()) || isOurs(el)) return true;
        if (!styles.has(el)) styles.set(el, styleOf(el));
        if (isHidden(el, styles.get(el), { aria: false })) return true;
        return el.getAttribute?.("aria-hidden") === "true" && !showsText(el);
      };
      // Text of a node that passed `hidden` (so its own `aria-hidden`, if any, was judged shown).
      const textOf = (el, max) => safeVisibleText(el, max, { ariaRoot: true });
      const pushLine = (kind, raw, inPanel, source) => {
        const text = cleanText(raw);
        if (lines.length >= maxLines || !text) return;
        const clipped = clip(text, maxLineChars);
        const prev = lines[lines.length - 1];
        if (prev && prev.text === clipped && prev.inPanel === inPanel) return;
        const hiddenIn = hiddenInArea(source, areas);
        lines.push({ kind, text: clipped, inPanel, ...(hiddenIn ? { area: hiddenIn.area.id, areaDirection: hiddenIn.direction } : {}) });
      };
      const isBlockLike = (el) => el?.nodeType === 1 && (fieldTags.has(el.localName) || atomicBlockTags.has(el.localName) ||
        atomicBlockRoles.has(roleOf(el)) || blockContainerTags.has(el.localName));
      const hasBlockDescendant = (el) => Array.from(el.children || []).some((child) =>
        !hidden(child) && (isBlockLike(child) || hasBlockDescendant(child)));
      const isAlert = (el) => ["alert", "status", "alertdialog"].includes(roleOf(el)) ||
        (el.getAttribute?.("aria-live") || "").toLowerCase() === "assertive";

      const walkChildren = (container, inPanel) => {
        let inline = [];
        let inlineFrom = null; // the first element the inline run came from, for its place
        const flush = () => {
          if (inline.length > 0) pushLine("text", inline.join(" "), inPanel, inlineFrom ?? container);
          inline = [];
          inlineFrom = null;
        };
        for (const child of container.childNodes || []) {
          if (lines.length >= maxLines) break;
          if (child.nodeType === 3) {
            const t = String(child.nodeValue ?? "").replace(/\s+/g, " ").trim();
            if (t) inline.push(t);
          } else if (child.nodeType === 1 && !emitted.has(child) && !hidden(child)) {
            if (isBlockLike(child) || hasBlockDescendant(child)) {
              flush();
              walkReadable(child, inPanel);
            } else {
              const t = textOf(child, maxLineChars);
              if (t) inline.push(t);
              if (t && !inlineFrom) inlineFrom = child;
              emitted.add(child);
            }
          }
        }
        flush();
      };

      const walkReadable = (root, inPanel) => {
        if (!root || root.nodeType !== 1 || lines.length >= maxLines || emitted.has(root) || hidden(root)) return;
        const tag = (root.localName || "").toLowerCase();
        const role = roleOf(root);
        // Form fields: label, state and current value (passwords masked).
        if (fieldTags.has(tag)) {
          if (inputType(root) === "hidden") return;
          const label = core.describe(root);
          const val = fullValueOf(root, label);
          const st = stateOf(root);
          pushLine("field", [label, st ? `[${st}]` : "", val ? `= ${val}` : ""].filter(Boolean).join(" "), inPanel, root);
          emitted.add(root);
          return;
        }
        // Headings, list items, rows, paragraphs: one line unless they hold nested list or table structure.
        if ((atomicBlockTags.has(tag) || atomicBlockRoles.has(role)) &&
          !root.querySelector?.("ul, ol, li, table, [role='listitem'], [role='row'], [role='dialog']")) {
          const text = textOf(root, maxLineChars);
          if (text) {
            const kind = isAlert(root) ? "alert"
              : /^h[1-6]$/.test(tag) || role === "heading" ? "heading"
                : tag === "li" || ["listitem", "option", "treeitem"].includes(role) ? "item"
                  : tag === "tr" || role === "row" ? "row" : "text";
            pushLine(kind, text, inPanel, root);
            emitted.add(root);
            return;
          }
        }
        // A leaf container (a card with icon + text + badge and no block children): one line.
        if (blockContainerTags.has(tag) && !hasBlockDescendant(root)) {
          const text = textOf(root, maxLineChars);
          if (text) {
            pushLine(isAlert(root) ? "alert" : "text", text, inPanel, root);
            emitted.add(root);
            return;
          }
        }
        const sr = openOrClosedShadowRoot(root);
        if (sr) walkChildren(sr, inPanel);
        walkChildren(root, inPanel);
      };

      const panels = Array.from(doc.querySelectorAll(popupSelector)).filter((el) => {
        if (hidden(el)) return false;
        const rect = rectOf(el);
        return rect.width > 0 || rect.height > 0;
      });
      for (const panel of panels.filter((el) => !panels.some((other) => other !== el && other.contains(el)))) {
        walkReadable(panel, true);
        emitted.add(panel);
      }
      const panelLines = lines.length;
      if (doc.body) walkReadable(doc.body, false);
      const canvasAreas = typedCanvases().length;
      return {
        ...(canvasAreas > 0 ? { canvasAreas } : {}),
        url: String(doc.location?.href ?? ""),
        title: doc.title ?? "",
        lines,
        totalLines: lines.length,
        panelLines,
        viewport: viewport(),
        frame: windowFrame(),
        scroll: scrollInfo(),
      };
    };

    return {
      cleanText, rectOf, viewport, windowFrame, scrollInfo, scrollableBox, scrollAreas, deepActiveElement, domBusy, isHidden,
      isEditable, fieldText, itemOf, noticesOf, gather, framesList, pageRead, locate, contextOf, fingerprintsOf,
      shadowRootOf: openOrClosedShadowRoot,
      // The page navigated: node ids start over.
      forgetNodes() {
        nodeIds = new WeakMap();
      },
    };
  },
};

globalThis.DsPickRead = DsPickRead;
