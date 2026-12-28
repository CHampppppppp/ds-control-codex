// DS Control (PICK-EGO): changing the page for pick: focusing a field, writing a value, scrolling. Not part of
// upstream Vimium.
//
// Clicks are not here (D1): the page never makes up pointer input. ds_pick_read.js's `locate` checks the element
// once and the App clicks the screen point for real. Writing is one attempt: a write that does not take is refused
// (`VALUE_NOT_SET`), never retried in the page (D1). The one fallback left in a write, and the scroll fallback, are
// named in the reply by code (`fallback`, `fallbackCode`, `fallbackReason` = code[:value]); words are the App's.

const DsPickPerform = {
  create({
    win = globalThis.window,
    doc = globalThis.document,
    read,
    select = (element) => globalThis.DomUtils.simulateSelect(element),
    isSelectable = (element) => globalThis.DomUtils.isSelectable(element),
  } = {}) {
    // Types whose caret can be placed (setSelectionRange throws on the others).
    const caretTypes = new Set(["text", "search", "url", "tel", "password"]);
    const hasCaret = (el) => el.localName === "textarea" ||
      (el.localName === "input" && caretTypes.has((el.getAttribute("type") || "text").toLowerCase()));
    const isTextual = (el) => Boolean(isSelectable(el)) || el.isContentEditable || el.localName === "textarea";
    const rawValue = (el) => read.fieldText(el, { mask: false }) ?? "";

    // Focus a field (text fields get Vimium's select, which puts the caret at the end). Returns whether it holds
    // focus now.
    const focus = (element) => {
      win.focus?.();
      if (isTextual(element)) {
        select(element);
        return true;
      }
      element.focus?.();
      return read.deepActiveElement() === element;
    };

    const sendInput = (el, text, mode) => {
      el.dispatchEvent(new (win.InputEvent || win.Event)("input", {
        bubbles: true, data: text, inputType: mode === "fill" ? "insertReplacementText" : "insertText",
      }));
      el.dispatchEvent(new win.Event("change", { bubbles: true }));
    };

    // A write that did not take: refused, never retried in the page (the App decides what to do next, D1).
    // `readBack` is what the field holds now (masked like any value the page reports); `why` is a code.
    const notSet = (el, why) => {
      const error = new Error("VALUE_NOT_SET");
      error.reply = { code: "VALUE_NOT_SET", readBack: read.fieldText(el) ?? "", ...(why ? { why } : {}) };
      return error;
    };

    // The value setter React and friends watch is the prototype's; an own `value` property would hide the write.
    // Returns the fallback code when the prototype has no setter and the plain property was written instead.
    const setNativeValue = (el, next) => {
      const proto = el.localName === "textarea" ? win.HTMLTextAreaElement?.prototype : win.HTMLInputElement?.prototype;
      const desc = (proto && Object.getOwnPropertyDescriptor(proto, "value")) ||
        Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el) || {}, "value");
      if (desc?.set) {
        desc.set.call(el, next);
        return null;
      }
      el.value = next;
      return "no-native-setter";
    };

    // Typing through the editor: select the target range, then execCommand insertText / delete. Returns null when it
    // took, else a code saying why not.
    const execInsert = (el, text, mode) => {
      if (typeof doc.execCommand !== "function") return "no-exec-command";
      if (el.isContentEditable) {
        const sel = win.getSelection?.();
        if (!sel || typeof doc.createRange !== "function") return "no-selection-api";
        const inside = sel.rangeCount > 0 && el.contains(sel.getRangeAt(0).commonAncestorContainer);
        if (mode === "fill" || !inside) {
          const range = doc.createRange();
          range.selectNodeContents(el);
          if (mode !== "fill") range.collapse(false);
          sel.removeAllRanges();
          sel.addRange(range);
        }
      } else if (mode === "fill") {
        el.select?.();
      }
      if (text.length === 0 && mode !== "fill") return null;
      try {
        const done = text.length === 0 ? doc.execCommand("delete", false) : doc.execCommand("insertText", false, text);
        return done ? null : "exec-command-refused";
      } catch {
        return "exec-command-threw";
      }
    };

    const classify = (el, before, target, mode) => {
      const after = rawValue(el);
      const shouldChange = mode === "fill" ? before !== target : target.length > 0;
      if (shouldChange && after === before) return "unchanged";
      if (mode === "fill" && after !== target) return "transformed";
      if (mode === "insert" && target.length > 0 && !after.includes(target)) return "transformed";
      return "exact";
    };

    // At most this many options are named in a NO_SUCH_OPTION refusal, each at most this long.
    const optionListMax = 12, optionLabelMax = 40;
    const normal = (s) => s.trim().replace(/\s+/g, " ").toLowerCase();

    // A native <select>: the option whose value or text is the text; else the one option equal to it after trimming,
    // collapsing spaces and ignoring case. Anything else is refused with the options there are (never the closest).
    const chooseOption = (el, text) => {
      const needle = text.trim();
      const opts = Array.from(el.options || []).filter((o) => !o.disabled);
      const label = (o) => (o.textContent || "").trim();
      let match = opts.find((o) => o.value === text || label(o) === needle);
      const exact = Boolean(match);
      if (!match) {
        const wanted = normal(text);
        const same = wanted ? opts.filter((o) => normal(o.value) === wanted || normal(label(o)) === wanted) : [];
        if (same.length === 1) match = same[0];
      }
      if (!match) {
        const names = opts.map((o) => label(o) || o.value).filter(Boolean);
        const shown = names.slice(0, optionListMax)
          .map((n) => (n.length > optionLabelMax ? `${n.slice(0, optionLabelMax - 1)}…` : n));
        if (names.length > optionListMax) shown.push("…");
        const error = new Error(shown.length > 0 ? `option-not-found:${shown.join(", ")}` : "option-not-found");
        error.reply = { code: "NO_SUCH_OPTION", options: shown, optionCount: names.length };
        throw error;
      }
      const index = Array.from(el.options).indexOf(match);
      el.value = match.value;
      el.selectedIndex = index; // after `value`: two options may share one value
      sendInput(el, match.value, "fill");
      if (el.selectedIndex !== index) throw notSet(el);
      // Equal only after normalising: what was chosen is said (`matchedOption`); it is not a fallback.
      return exact ? { fillStatus: "exact" } : { fillStatus: "transformed", matchedOption: label(match) || match.value };
    };

    // Write `text` into a field once. Returns { fillStatus, fallback?, fallbackCode?, fallbackReason?, matchedOption?,
    // pending? }; `pending` lets the caller check again after the page's own handlers ran (controlled inputs revert
    // late). A write that does not take throws VALUE_NOT_SET; nothing is retried here.
    const input = (element, { mode = "fill", text = "" }) => {
      win.focus?.();
      element.focus?.();
      if (element.localName === "select") return chooseOption(element, text);
      const before = rawValue(element);
      let fallbackCode = null;
      if (element.isContentEditable) {
        const failed = execInsert(element, text, mode);
        if (failed) throw notSet(element, failed);
      } else {
        const current = String(element.value ?? "");
        let start = typeof element.selectionStart === "number" ? element.selectionStart : null;
        let end = typeof element.selectionEnd === "number" ? element.selectionEnd : null;
        // `insert` must not wipe text a focus handler auto-selected.
        if (mode !== "fill" && (start == null || end == null || (start === 0 && end === current.length && current.length > 0))) {
          start = end = current.length;
        }
        const next = mode === "fill" ? text : current.slice(0, start) + text + current.slice(end);
        fallbackCode = setNativeValue(element, next);
        if (hasCaret(element)) {
          const caret = mode === "fill" ? text.length : start + text.length;
          element.setSelectionRange(caret, caret);
        }
        sendInput(element, text, mode);
      }
      const fillStatus = classify(element, before, text, mode);
      if (fillStatus === "unchanged") throw notSet(element);
      return {
        fillStatus,
        ...(fallbackCode ? { fallback: true, fallbackCode, fallbackReason: fallbackCode } : {}),
        pending: { element, before, text, mode },
      };
    };

    // After the page had a turn: a controlled input may have put its old value back. Throws VALUE_NOT_SET then.
    const recheck = ({ element, before, text, mode }) => {
      const fillStatus = classify(element, before, text, mode);
      if (fillStatus === "unchanged") throw notSet(element, "reverted");
      return { fillStatus };
    };

    // Scroll the box that holds `anchor` (else the page) by dx, dy. Returns how far it moved and what moved; when the
    // box did not move and the window did instead, that is reported as a fallback.
    const scroll = (anchor, dx, dy) => {
      const box = read.scrollableBox(anchor);
      const at = () => (box ? [box.scrollLeft, box.scrollTop] : [win.scrollX ?? 0, win.scrollY ?? 0]);
      const [x0, y0] = at();
      (box || win).scrollBy({ left: dx, top: dy, behavior: "instant" });
      const [x1, y1] = at();
      if (!box || x1 !== x0 || y1 !== y0) return { dx: x1 - x0, dy: y1 - y0, scrolled: box ? "element" : "window" };
      const wx0 = win.scrollX ?? 0, wy0 = win.scrollY ?? 0;
      win.scrollBy({ left: dx, top: dy, behavior: "instant" });
      const moved = { dx: (win.scrollX ?? 0) - wx0, dy: (win.scrollY ?? 0) - wy0 };
      return {
        ...moved, scrolled: "window", fallback: true,
        fallbackCode: "scroll-box-stuck", fallbackValues: { box: box.localName },
        fallbackReason: `scroll-box-stuck:${box.localName}`,
      };
    };

    // Scroll one chosen box (`dsctl pick scroll --in`) by dx, dy. Only that box: when it does not move it is at its
    // edge, and nothing else is scrolled instead.
    const scrollIn = (box, dx, dy) => {
      const x0 = box.scrollLeft, y0 = box.scrollTop;
      box.scrollBy({ left: dx, top: dy, behavior: "instant" });
      return { dx: box.scrollLeft - x0, dy: box.scrollTop - y0, scrolled: "element" };
    };

    return { focus, isTextual, input, recheck, scroll, scrollIn };
  },
};

globalThis.DsPickPerform = DsPickPerform;
