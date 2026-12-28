// DS Control (TSK-VIMIUM): the pure part of gamepad selection, shared by the page script
// (content_scripts/ds_gamepad.js) and its tests. Not part of upstream Vimium.
//
// An "item" is { id, kind, label, rect: {left, top, width, height} } in viewport pixels. The same model goes to
// DS Control (and later to AGENT-WEB), so it stays plain data: no elements, no functions.

const DsGamepadCore = {
  // DS Control (PICK-PAD): the numbers inside pickNext, named. The app's Swift port (Sources/ds-pad/PickRules.swift)
  // holds the same four; Tests/Fixtures/pick-direction-cases.json pins both sides.
  rules: { coneDegrees: 60, sideWeight: 3, bandBonus: 1e4, overlap: 0.25 },

  // How to name what an element is; DS Control uses it for the cue (a field gets "focus", the rest a click).
  kindOf(element) {
    const tag = element.localName;
    const role = (element.getAttribute?.("role") || "").trim().toLowerCase();
    if ((tag === "a" && element.hasAttribute("href")) || role === "link") return "link";
    if (tag === "textarea" || element.isContentEditable || ["textbox", "searchbox", "spinbutton"].includes(role)) {
      return "input";
    }
    if (tag === "select") return "select";
    if (tag === "input") {
      const type = (element.getAttribute("type") || "text").toLowerCase();
      if (["checkbox", "radio"].includes(type) || role === "switch") return "toggle";
      if (["button", "submit", "reset", "image", "color", "file"].includes(type)) return "button";
      return "input";
    }
    if (["checkbox", "radio", "switch", "menuitemcheckbox", "menuitemradio"].includes(role)) return "toggle";
    if (["combobox", "listbox"].includes(role)) return "select";
    if (tag === "button" || tag === "summary" || ["button", "tab", "option", "menuitem", "treeitem"].includes(role)) {
      return "button";
    }
    return "other";
  },

  // A short, human label: aria-label, aria-labelledby, <label>, compact field-row title, selected <option>, text, placeholder / title / alt / name.
  describe(element) {
    const clean = (v) => String(v || "").replace(/\s+/g, " ").trim();
    const textWithoutControls = (node) => {
      if (!node) return "";
      if (node.nodeType === 3) return node.nodeValue || "";
      if (node.nodeType !== 1 || node === element) return "";
      const t = (node.localName || "").toLowerCase();
      if (["input", "textarea", "select", "button", "script", "style", "svg"].includes(t)) return "";
      let out = "";
      for (const ch of node.childNodes || []) out += ` ${textWithoutControls(ch)}`;
      return out;
    };
    const kind = this.kindOf(element);
    let labelledBy = null;
    const refIds = element.getAttribute?.("aria-labelledby");
    if (refIds && element.ownerDocument) {
      labelledBy = refIds.split(/\s+/).map((id) => id ? element.ownerDocument.getElementById(id)?.textContent || "" : "").join(" ");
    }
    let htmlLabel = null;
    if (element.labels?.length) {
      htmlLabel = Array.from(element.labels).map((l) => clean(textWithoutControls(l))).filter(Boolean).join(" ");
    }
    let fieldLabel = null;
    if (!htmlLabel && ["input", "select", "toggle"].includes(kind)) {
      const stopTags = new Set(["body", "html", "form", "main", "table", "dialog"]);
      let branch = element;
      let anc = element.parentElement;
      for (let depth = 0; anc && depth < 3 && !stopTags.has(anc.localName || ""); depth += 1, branch = anc, anc = anc.parentElement) {
        const controls = anc.querySelectorAll?.('input:not([type="hidden"]), textarea, select, [role="combobox"], [role="textbox"], [role="switch"]');
        if (controls && controls.length > 1) break;
        const lbl = anc.querySelector?.("label, legend, dt");
        if (lbl && lbl !== element) {
          const t = clean(textWithoutControls(lbl)).replace(/[\s*:：]+$/, "");
          if (t && t.length <= 60) { fieldLabel = t; break; }
        }
        for (const sib of anc.children || []) {
          if (sib === branch) break;
          const head = sib.querySelector?.("label, dt, legend, strong, b, code") || sib.firstElementChild || sib;
          const t = clean(textWithoutControls(head)).replace(/[\s*:：]+$/, "");
          if (t && t.length <= 60) { fieldLabel = t; break; }
        }
        if (fieldLabel) break;
      }
    }
    const selectedOptionText = element.localName === "select" && element.selectedOptions?.length
      ? Array.from(element.selectedOptions).map((o) => o.textContent || "").join(", ")
      : null;
    const isInput = kind === "input";
    const pick = [
      element.getAttribute?.("aria-label"),
      labelledBy,
      htmlLabel,
      fieldLabel,
      selectedOptionText,
      isInput ? null : element.innerText,
      isInput ? null : element.textContent,
      element.getAttribute?.("placeholder"),
      element.getAttribute?.("title"),
      element.getAttribute?.("alt"),
      ["input", "select", "toggle"].includes(kind) ? element.getAttribute?.("name") : null,
      kind === "button" && element.localName === "input" ? element.value : null,
    ];
    for (const value of pick) {
      const text = clean(value);
      if (text) return text.length > 80 ? text.slice(0, 79) + "…" : text;
    }
    return "";
  },

  center(rect) {
    return { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 };
  },

  // The overlap of two rects, or null when it is thinner than `min` either way.
  intersect(a, b, min = 0) {
    const left = Math.max(a.left, b.left);
    const top = Math.max(a.top, b.top);
    const right = Math.min(a.left + a.width, b.left + b.width);
    const bottom = Math.min(a.top + a.height, b.top + b.height);
    if (right - left <= min || bottom - top <= min) return null;
    return { left, top, width: right - left, height: bottom - top };
  },

  // DS Control (PICK-EGO D1): a point in the top frame's viewport (CSS pixels) as a point on the screen, from the
  // window geometry every list / status reply carries as `frame` ({screenX, screenY, outerWidth, outerHeight,
  // innerWidth, innerHeight}). The browser's toolbars sit above the page; side borders split evenly. Assumes 100 %
  // page zoom (the reply also carries the viewport point and frame, so the App can check). Shared by the page
  // (ds_pick_read.js) and the background (ds_bridge.js, for points inside child frames).
  screenPoint(point, frame) {
    const side = Math.max(0, ((frame?.outerWidth ?? 0) - (frame?.innerWidth ?? 0)) / 2);
    const top = Math.max(0, (frame?.outerHeight ?? 0) - (frame?.innerHeight ?? 0) - side);
    return { x: Math.round((frame?.screenX ?? 0) + side + point.x), y: Math.round((frame?.screenY ?? 0) + top + point.y) };
  },

  visible(rect, viewport) {
    return rect.left + rect.width > 0 && rect.top + rect.height > 0 && rect.left < viewport.width &&
      rect.top < viewport.height;
  },

  // Where the selection starts: the focused element if it is one of the items, otherwise the visible item nearest
  // the top-left third of the viewport (where reading starts). Returns an index or -1.
  pickInitial(items, viewport, focusedId) {
    if (items.length === 0) return -1;
    if (focusedId != null) {
      const index = items.findIndex((item) => item.id === focusedId);
      if (index >= 0 && this.visible(items[index].rect, viewport)) return index;
    }
    const anchor = { x: viewport.width / 3, y: viewport.height / 3 };
    return this.nearest(items, anchor, (item) => this.visible(item.rect, viewport));
  },

  nearest(items, point, allowed = () => true) {
    let best = -1, bestDistance = Infinity;
    items.forEach((item, index) => {
      if (!allowed(item)) return;
      const c = this.center(item.rect);
      const d = Math.hypot(c.x - point.x, c.y - point.y);
      if (d < bestDistance) bestDistance = d, best = index;
    });
    return best;
  },

  // The next item in a direction: candidates must lie ahead (their near edge past the current centre, within a
  // 60° half-angle cone measured from centres); the score favours small distance along the direction and
  // penalises sideways offset three times as much. Items in the same row/column (overlapping band) win ties.
  // Returns an index, or -1 for a wall.
  pickNext(items, current, direction) {
    if (current < 0 || current >= items.length) return -1;
    const from = items[current].rect, c = this.center(from);
    const axis = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] }[direction];
    if (!axis) return -1;
    const rules = this.rules, cone = Math.tan(rules.coneDegrees * Math.PI / 180);
    let best = -1, bestScore = Infinity;
    items.forEach((item, index) => {
      if (index === current) return;
      const r = item.rect, p = this.center(r);
      const dx = p.x - c.x, dy = p.y - c.y;
      const along = dx * axis[0] + dy * axis[1];
      const side = Math.abs(dx * axis[1] - dy * axis[0]);
      if (along <= 0) return;
      // The near edge must be past our centre, so an element that only overlaps us is not "ahead".
      const nearEdge = axis[0] > 0 ? r.left - c.x : axis[0] < 0 ? c.x - (r.left + r.width)
        : axis[1] > 0 ? r.top - c.y : c.y - (r.top + r.height);
      if (nearEdge < -Math.min(r.width, r.height) * rules.overlap) return;
      if (side > along * cone) return;
      const band = axis[0] !== 0
        ? r.top < from.top + from.height && r.top + r.height > from.top
        : r.left < from.left + from.width && r.left + r.width > from.left;
      const score = along + rules.sideWeight * side - (band ? rules.bandBonus : 0);
      if (score < bestScore) bestScore = score, best = index;
    });
    return best;
  },

  // After scrolling: keep the selection if it is still visible, otherwise jump to the visible item nearest where
  // it was on screen. Returns { index, snapped }.
  snap(items, current, viewport, lastCenter) {
    if (current >= 0 && current < items.length && this.visible(items[current].rect, viewport)) {
      return { index: current, snapped: false };
    }
    const point = lastCenter ?? { x: viewport.width / 2, y: viewport.height / 2 };
    const clamped = {
      x: Math.max(0, Math.min(viewport.width, point.x)),
      y: Math.max(0, Math.min(viewport.height, point.y)),
    };
    const index = this.nearest(items, clamped, (item) => this.visible(item.rect, viewport));
    return { index, snapped: index >= 0 && index !== current };
  },
};

globalThis.DsGamepadCore = DsGamepadCore;
