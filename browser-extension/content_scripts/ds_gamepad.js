// DS Control (TSK-VIMIUM): gamepad selection on the page. Not part of upstream Vimium.
//
// DS Control sends commands (through background_scripts/ds_bridge.js) to the frames of the active tab. This file
// routes them and keeps the session: which elements are listed, their ids, the selection the gamepad moves, and what
// the overlay shows. Reading is ds_pick_read.js, writing and scrolling ds_pick_perform.js, drawing
// ds_pick_overlay.js. Commands and results are in browser-extension/PROTOCOL.md.
//
// Ids are "<generation>:<n>": an element keeps its id while it stays in this document; the generation moves on when
// the page goes away (pageHidden), so an old id is refused (`stale-id`) instead of landing on another element.

// Ask the MAIN-world hook (ds_page_hook.js) which elements have page click listeners. It answers synchronously with a
// list of paths; nothing is written to the page. Returns { elements: Set, missing?: reason }.
const dsPageListeners = (win, doc, shadowRootOf) => {
  let answer = null;
  const take = (event) => {
    answer = event.detail;
  };
  win.addEventListener("__ds_control_listeners__", take);
  win.dispatchEvent(new win.CustomEvent("__ds_control_list_listeners__"));
  win.removeEventListener("__ds_control_listeners__", take);
  if (typeof answer !== "string") return { elements: new Set(), missing: "page hook did not answer" };
  let paths;
  try {
    paths = JSON.parse(answer);
  } catch (error) {
    return { elements: new Set(), missing: `page hook answer unreadable (${error.message})` };
  }
  const lists = new Map();
  const all = (root) => {
    if (!lists.has(root)) lists.set(root, root.querySelectorAll("*"));
    return lists.get(root);
  };
  const elements = new Set();
  for (const path of Array.isArray(paths) ? paths : []) {
    let root = doc;
    let el = null;
    for (let k = 0; k < path.length && root; k += 1) {
      el = all(root)[path[k]] ?? null;
      root = el && k < path.length - 1 ? shadowRootOf(el) : null;
    }
    if (el) elements.add(el);
  }
  return { elements };
};

const DsGamepad = {
  create({
    win = globalThis.window,
    doc = globalThis.document,
    core = globalThis.DsGamepadCore,
    collect,
    select,
    isSelectable,
    isScrollable,
    openOrClosedShadowRoot,
    emit = () => {},
  } = {}) {
    let listenerHook = null; // why the last listing had no page listeners, or null
    const read = globalThis.DsPickRead.create({
      win, doc, core, collect, isSelectable, isScrollable, openOrClosedShadowRoot,
      listened: () => {
        const answer = dsPageListeners(win, doc, (el) => read.shadowRootOf(el));
        listenerHook = answer.missing ?? null;
        return answer.elements;
      },
    });
    const perform = globalThis.DsPickPerform.create({ win, doc, read, select, isSelectable });
    const overlay = globalThis.DsPickOverlay.create({ doc, core, viewport: read.viewport });

    let generation = 1;
    let open = false;
    let filteredOpen = false;
    let listedWhileClosed = false;
    let entries = []; // [{ id, element, item, external? }]
    const elementByHandle = new Map(); // id -> Element, for this document's lifetime
    let handleByElement = new WeakMap();
    let nextHandleIndex = 0;
    let current = -1;
    let lastCenter = null;
    // DS Control (UNIFY): the selection's colour, `#rrggbb` from the app; null draws the default.
    let accent = null;
    // PICK-AGENT: bar (`null` hidden, `{ title, hints, label? }` custom, `undefined` the gamepad's), bubble
    // (`{ title, text, payloadLabel, payload, targetId }`), queued banner (`string | null`).
    let barConfig;
    let bubbleConfig = null;
    let bannerText = null;
    let candidateIds = new Set();
    // DS Control (GO-6): a drag's arrow, from one listed element to another or by an offset in CSS px.
    let arrowConfig = null;
    let pulseActive = false;
    let listeningViewport = false;
    let lastInputCheck = null;

    const stale = () => new Error("stale-id");
    // A refusal with extra reply fields (e.g. `by`).
    const refusal = ({ error, by }) => Object.assign(new Error(error), { reply: by ? { by } : {} });

    const handleFor = (element) => {
      let id = handleByElement.get(element);
      if (!id || !id.startsWith(`${generation}:`)) {
        id = `${generation}:${nextHandleIndex++}`;
        handleByElement.set(element, id);
      }
      elementByHandle.set(id, element);
      return id;
    };

    // Ids across node re-creation (a framework re-renders a panel and the same control gets a new node). Kept
    // conservative: a listed element that has no id yet inherits the id of a bound element that has left the
    // document only when both have the same fingerprint (kind, role, accessible name, nearest named container and
    // the ordinal among equal ones) and that fingerprint's kind-role-name-container is held by exactly one lost
    // element and exactly one new element. Anything less certain gets a new id: an id never moves to another control.
    const fingerprintByHandle = new Map(); // id -> { base, key } when it was last listed
    const carriedIds = (gathered, prints) => {
      const lost = new Map(); // base -> [{ id, key }]
      for (const [id, el] of elementByHandle) {
        if (el.isConnected !== false) continue;
        elementByHandle.delete(id);
        const print = fingerprintByHandle.get(id);
        fingerprintByHandle.delete(id);
        if (print) lost.set(print.base, [...(lost.get(print.base) ?? []), { id, key: print.key }]);
      }
      const fresh = new Map(); // base -> [index]
      gathered.forEach(({ element }, i) => {
        if (handleByElement.get(element)?.startsWith(`${generation}:`)) return;
        fresh.set(prints[i].base, [...(fresh.get(prints[i].base) ?? []), i]);
      });
      const carried = new Map(); // gathered index -> id
      for (const [base, gone] of lost) {
        const arrived = fresh.get(base) ?? [];
        if (gone.length === 1 && arrived.length === 1 && prints[arrived[0]].key === gone[0].key) carried.set(arrived[0], gone[0].id);
      }
      return carried;
    };

    const bind = (gathered) => {
      const prints = read.fingerprintsOf(gathered.map(({ element }) => element));
      const carried = carriedIds(gathered, prints);
      return gathered.map(({ element, rect }, i) => {
        if (carried.has(i)) handleByElement.set(element, carried.get(i));
        const id = handleFor(element);
        fingerprintByHandle.set(id, prints[i]);
        return { id, element, item: read.itemOf(element, rect, id) };
      });
    };

    const resolveBound = (id) => {
      if (typeof id !== "string" || !id.startsWith(`${generation}:`)) return null;
      const el = elementByHandle.get(id);
      if (!el || el.isConnected === false) {
        elementByHandle.delete(id);
        return null;
      }
      return read.isHidden(el, undefined, { transparent: false }) ? null : el;
    };

    // The entry an id names (the selection when id is null): listed now, or bound earlier in this document.
    const targetFor = (id) => {
      const found = id == null ? entries[current] : entries.find((entry) => entry.id === id);
      if (id == null && !found) throw new Error("nothing-selected");
      if (found) {
        if (!found.external && found.element.isConnected === false) throw stale();
        return found;
      }
      const element = resolveBound(id);
      if (!element) throw stale();
      return { id, element, item: read.itemOf(element, read.rectOf(element), id) };
    };

    const focusedTarget = () => {
      const element = read.deepActiveElement();
      if (!read.isEditable(element)) throw new Error("no-focused-input");
      const id = handleFor(element);
      return { id, element, item: entries.find((entry) => entry.element === element)?.item ?? read.itemOf(element, read.rectOf(element), id) };
    };

    const items = () => entries.map((entry) => entry.item);
    const summary = (extra = {}) => ({
      count: entries.length,
      selected: current >= 0 ? entries[current].item : null,
      viewport: read.viewport(),
      ...extra,
    });

    const draw = () => overlay.draw({
      open, entries, current, candidateIds, arrow: arrowConfig, pulse: pulseActive, bar: barConfig, bubble: bubbleConfig, banner: bannerText, accent,
    });
    const hideOrDraw = () => (open || bannerText ? draw() : overlay.remove());

    const onViewportChange = () => {
      if (!open) return;
      for (const entry of entries) {
        if (entry.element) entry.item.rect = { ...read.rectOf(entry.element) };
      }
      draw();
    };

    const syncViewportListeners = (shouldListen) => {
      if (shouldListen === listeningViewport) return;
      const method = shouldListen ? "addEventListener" : "removeEventListener";
      win[method]?.("scroll", onViewportChange, true);
      win[method]?.("resize", onViewportChange);
      listeningViewport = shouldListen;
    };

    const remember = () => {
      if (current >= 0) lastCenter = core.center(entries[current].item.rect);
    };

    const close = () => {
      open = false;
      filteredOpen = false;
      listedWhileClosed = false;
      barConfig = undefined;
      bubbleConfig = null;
      candidateIds = new Set();
      arrowConfig = null;
      pulseActive = false;
      entries = [];
      current = -1;
      syncViewportListeners(false);
      hideOrDraw();
    };

    const refresh = () => {
      const before = current >= 0 ? entries[current].element : null;
      entries = bind(read.gather());
      const snapped = core.snap(items(), before ? entries.findIndex((entry) => entry.element === before) : -1, read.viewport(), lastCenter);
      current = snapped.index;
      remember();
      draw();
      return snapped.snapped;
    };

    // `hints.open`: the accent, the top bar and the bubble the App asked for.
    const readOpenLook = (args) => {
      accent = /^#[0-9a-f]{6}$/i.test(string(args?.color)) ? args.color : null;
      if (args?.hideBar === true) barConfig = null;
      else if (args?.bar && typeof args.bar === "object") {
        barConfig = {
          title: String(args.bar.title ?? ""),
          hints: Array.isArray(args.bar.hints) ? args.bar.hints : [],
          ...(typeof args.bar.label === "string" ? { label: args.bar.label } : {}),
        };
      } else barConfig = undefined;
      const b = args?.bubble;
      bubbleConfig = b && typeof b === "object" && (string(b.text) || string(b.payload)) ? {
        title: String(b.title ?? ""),
        text: string(b.text),
        payloadLabel: string(b.payloadLabel),
        payload: string(b.payload),
        targetId: typeof b.targetId === "string" ? b.targetId : null,
      } : null;
    };

    // `hints.open`: which elements get markers — the listed ones again (same ids), or a fresh gather, narrowed to
    // `onlyIds`, plus the elements of child frames the App passed in.
    const openEntries = (args, onlyIds) => {
      const hasOnlyIds = onlyIds?.length > 0;
      const reuse = Boolean(args?.keepGeneration) || (listedWhileClosed && entries.length > 0);
      listedWhileClosed = false;
      if (reuse && hasOnlyIds) {
        entries = onlyIds.map(resolveBound).flatMap((el, i) =>
          el ? [{ id: onlyIds[i], element: el, item: read.itemOf(el, read.rectOf(el), onlyIds[i]) }] : []);
      } else {
        entries = bind(read.gather());
        if (hasOnlyIds) entries = entries.filter((entry) => onlyIds.includes(entry.id));
      }
      filteredOpen = hasOnlyIds;
      for (const ext of Array.isArray(args?.externalItems) ? args.externalItems : []) {
        if (typeof ext?.id !== "string" || (hasOnlyIds && !onlyIds.includes(ext.id)) || entries.some((e) => e.id === ext.id)) continue;
        entries.push({ id: ext.id, element: null, external: true, item: ext });
      }
    };

    // `hints.open`: the asked-for selection (gone: the markers close and the id is stale), else the focused element or
    // the one near the top left.
    const selectOnOpen = (args) => {
      if (args?.selectedId != null) {
        current = entries.findIndex((entry) => entry.id === args.selectedId);
        if (current < 0) {
          close();
          throw stale();
        }
        return;
      }
      const active = read.deepActiveElement();
      current = core.pickInitial(items(), read.viewport(), entries.find((entry) => entry.element === active)?.id);
    };

    const inputReply = (element, id, text, outcome) => {
      const updated = read.itemOf(element, read.rectOf(element), id);
      return {
        activated: updated,
        selected: updated,
        focused: true,
        enteredLength: text.length,
        ...outcome,
        valuePreview: updated.valuePreview ?? null,
        viewport: read.viewport(),
      };
    };

    // Scroll areas (boxes other than the page with more content), with ids from the elements' id space: an area keeps
    // its id while its node stays in this document, and `page.scroll {in}` / `element.resolve` take it.
    const boundAreas = () => read.scrollAreas().map((area) => ({ ...area, id: handleFor(area.element) }));
    const areaItem = ({ element, ...area }) => area;

    const listReply = (listed) => ({
      items: listed,
      scrollAreas: boundAreas().map(areaItem),
      generation,
      viewport: read.viewport(),
      frame: read.windowFrame(),
      scroll: read.scrollInfo(),
      notices: read.noticesOf(),
      domMutating: read.domBusy(),
      open,
      ...(listenerHook ? { listenerHook } : {}),
    });

    const string = (v) => (typeof v === "string" ? v : "");
    const finite = (v) => (typeof v === "number" && Number.isFinite(v) ? v : null);
    // { from, to } or { from, dx, dy }; anything else draws no arrow.
    const readArrow = (arrow) => {
      if (typeof arrow?.from !== "string") return null;
      if (typeof arrow.to === "string") return { from: arrow.from, to: arrow.to };
      const dx = finite(arrow.dx), dy = finite(arrow.dy);
      return dx === null || dy === null ? null : { from: arrow.from, dx, dy };
    };

    const commands = {
      "hints.open"(args) {
        readOpenLook(args);
        const allowEmpty = args?.allowEmpty === true;
        pulseActive = args?.pulse === true;
        const onlyIds = Array.isArray(args?.onlyIds) ? args.onlyIds : null;
        if (onlyIds?.length === 0 && allowEmpty) {
          entries = [];
          current = -1;
          open = true;
          filteredOpen = true;
          syncViewportListeners(true);
          draw();
          return { count: 1, selected: null, viewport: read.viewport() };
        }
        openEntries(args, onlyIds);
        open = true;
        candidateIds = new Set(Array.isArray(args?.candidates) ? args.candidates.filter((id) => typeof id === "string") : []);
        arrowConfig = readArrow(args?.arrow);
        selectOnOpen(args);
        lastCenter = null;
        remember();
        if (entries.length === 0 && !allowEmpty) {
          close();
        } else {
          syncViewportListeners(true);
          draw();
        }
        return summary({ count: entries.length === 0 && allowEmpty ? 1 : entries.length });
      },

      "hints.move"({ direction }) {
        if (!open) throw new Error("not-open");
        const next = core.pickNext(items(), current, direction);
        if (next < 0) return summary({ moved: false });
        current = next;
        const { element, item } = entries[current];
        // The person moved the selection: bring it fully into view if it pokes out.
        if (element && (item.rect.top < 0 || item.rect.top + item.rect.height > win.innerHeight)) {
          element.scrollIntoView?.({ block: "nearest", inline: "nearest" });
          entries[current].item.rect = read.rectOf(element);
        }
        remember();
        draw();
        return summary({ moved: true });
      },

      "hints.select"({ id, bubbleTargetId }) {
        if (!open) throw new Error("not-open");
        const index = entries.findIndex((entry) => entry.id === id);
        if (index < 0) throw stale();
        current = index;
        if (bubbleConfig && typeof bubbleTargetId === "string") bubbleConfig = { ...bubbleConfig, targetId: bubbleTargetId };
        remember();
        draw();
        return summary({ moved: true });
      },

      "hints.banner"({ text = null, color } = {}) {
        if (/^#[0-9a-f]{6}$/i.test(string(color))) accent = color;
        bannerText = string(text) || null;
        hideOrDraw();
        return { banner: bannerText };
      },

      // Open the selection (or `id`). A field is focused here; anything else needs a real click, so this checks it
      // once (read.locate) and answers the screen point (`realClick`) for the App to click (D1). `newTab` only names
      // the link; the background opens the tab.
      "hints.activate"({ newTab = false, id, keepOverlay = false, focusOnly = false } = {}) {
        if (!open && id == null) throw new Error("not-open");
        const target = targetFor(id);
        const result = summary({ activated: target.item, selected: target.item, focused: false });
        if (target.external) {
          if (!keepOverlay) close();
          return { ...result, externalId: target.item.id };
        }
        if (newTab) {
          if (!target.item.href) throw new Error("not-a-link");
          return { ...result, openInNewTab: target.item.href };
        }
        if (focusOnly || perform.isTextual(target.element)) {
          if (!keepOverlay) close();
          return { ...result, focused: perform.focus(target.element) };
        }
        const located = read.locate(target.element);
        if (!located.ok) throw refusal(located);
        if (!keepOverlay) close();
        return { ...result, realClick: located.realClick, viewportPoint: located.viewportPoint };
      },

      // D1: the actionability check alone, for an element the App is about to click. Reads only.
      "element.locate"({ id } = {}) {
        const target = targetFor(id);
        if (target.external) return { externalId: target.item.id }; // a child frame's element: the background asks it
        const located = read.locate(target.element);
        if (!located.ok) throw refusal(located);
        return { id: target.id ?? target.item.id, rect: read.rectOf(target.element), realClick: located.realClick, viewportPoint: located.viewportPoint, viewport: read.viewport() };
      },

      // An id from an earlier list that the last list left out (another page of it, a filter, a panel that covered
      // it): answered once when this document still holds the element, connected and not hidden. Reads only.
      "element.resolve"({ id } = {}) {
        const element = resolveBound(id);
        if (!element) throw stale();
        return { item: read.itemOf(element, read.rectOf(element), id) };
      },

      "element.input"({ id = null, mode = "fill", text = "", keepOverlay = false } = {}) {
        const target = id != null ? targetFor(id) : focusedTarget();
        if (target.external) throw stale();
        if (!read.isEditable(target.element)) throw new Error("not-editable");
        const str = String(text ?? "");
        if (!keepOverlay) close();
        const { pending, ...outcome } = perform.input(target.element, { mode, text: str });
        lastInputCheck = pending ? { pending, id: target.id ?? target.item.id } : null;
        return inputReply(target.element, target.id ?? target.item.id, str, outcome);
      },

      "hints.close"() {
        close();
        return { closed: true };
      },

      // `in`: a scroll area's id, or any element's id meaning the nearest box around it that scrolls. Only that box
      // moves; the markers stay as they are (the area is the one highlighted).
      "page.scroll"({ dx = 0, dy = 0, in: within = null } = {}) {
        if (within != null) {
          const element = resolveBound(within);
          if (!element) throw stale();
          const box = read.scrollableBox(element);
          if (!box) throw new Error("not-scrollable");
          const result = perform.scrollIn(box, dx, dy);
          if (open) onViewportChange();
          return { ...result, in: within };
        }
        const anchor = current >= 0
          ? entries[current].element
          : (doc.elementFromPoint?.((win.innerWidth || 1000) / 2, (win.innerHeight || 800) / 2) ?? null);
        const result = perform.scroll(anchor, dx, dy);
        if (open && (result.dx !== 0 || result.dy !== 0)) {
          const snapped = refresh();
          Object.assign(result, summary(), { snapped });
          if (snapped) emit("hints.refreshed", summary({ snapped: true }));
        }
        return result;
      },

      // For AGENT-WEB / PICK-AGENT: what is on screen now, without opening the markers.
      "elements.list"({ refresh: forceRefresh = false } = {}) {
        if (!open) {
          entries = bind(read.gather());
          listedWhileClosed = true;
          return listReply(items());
        }
        return listReply(filteredOpen || forceRefresh ? bind(read.gather()).map((e) => e.item) : items());
      },

      "frames.list"() {
        return read.framesList();
      },

      "page.status"() {
        return {
          url: String(doc.location?.href ?? ""),
          title: doc.title ?? "",
          open,
          viewport: read.viewport(),
          frame: read.windowFrame(),
          scroll: read.scrollInfo(),
        };
      },

      // For AGENT-WEB / PICK-AGENT (`dsctl pick read`): structured visible text, open popups first.
      "page.read"() {
        const areas = boundAreas();
        return { ...read.pageRead({ areas }), scrollAreas: areas.map(areaItem) };
      },
    };

    const handleSync = (command, args = {}) => {
      const fn = commands[command];
      if (!fn) return { ok: false, error: "unknown-command" };
      try {
        return { ok: true, result: fn(args || {}) };
      } catch (error) {
        return { ok: false, error: error?.message || String(error), ...(error?.reply || {}) };
      }
    };

    return {
      get open() { return open; },
      get selectedIndex() { return current; },
      handle: handleSync,
      // element.input checks again after the page had a turn: controlled inputs can put their old value back.
      async handleAsync(command, args = {}) {
        const res = handleSync(command, args);
        if (command !== "element.input" || !res.ok || !lastInputCheck) return res;
        const { pending, id } = lastInputCheck;
        lastInputCheck = null;
        await new Promise((resolve) => (win.setTimeout || globalThis.setTimeout)(resolve, 0));
        if (pending.element.isConnected === false) return { ...res, result: { ...res.result, elementGone: true } };
        let again;
        try {
          again = perform.recheck(pending);
        } catch (error) {
          return { ok: false, error: error?.message || String(error), ...(error?.reply || {}) };
        }
        return { ...res, result: inputReply(pending.element, id, pending.text, { ...res.result, fillStatus: again.fillStatus }) };
      },
      // The page is going away: invalidate its ids and tell DS Control, which closes its layer.
      pageHidden() {
        generation += 1;
        nextHandleIndex = 0;
        elementByHandle.clear();
        fingerprintByHandle.clear();
        handleByElement = new WeakMap();
        read.forgetNodes();
        if (!open) return;
        close();
        emit("hints.closed", { reason: "page-hidden" });
      },
    };
  },
};

globalThis.DsGamepad = DsGamepad;

// Wire up as a real content script in top and child frames (tests load this file without `chrome`).
// Only the top frame draws overlays and emits `pagehide -> hints.closed`; child frames answer element/input/read queries.
if (globalThis.chrome?.runtime?.onMessage && !globalThis.dsGamepadTesting) {
  const isTopFrame = globalThis.top === globalThis.self;
  const warn = (event, error) => console.warn(`DS Control: event ${event} not delivered (${error?.message || error})`);
  const gamepad = DsGamepad.create({
    emit: (event, data) => {
      if (!isTopFrame) return;
      try {
        chrome.runtime.sendMessage({ handler: "dsGamepadEvent", event, data })?.catch?.((error) => warn(event, error));
      } catch (error) {
        warn(event, error); // the extension was reloaded under the page
      }
    },
  });
  globalThis.dsGamepad = gamepad;
  chrome.runtime.onMessage.addListener((request, _sender, sendResponse) => {
    if (request?.handler !== "dsGamepad") return false;
    if (request.command === "element.input") {
      gamepad.handleAsync(request.command, request.args).then(sendResponse);
      return true;
    }
    sendResponse(gamepad.handle(request.command, request.args));
    return false;
  });
  if (isTopFrame) globalThis.addEventListener("pagehide", () => gamepad.pageHidden());
}
