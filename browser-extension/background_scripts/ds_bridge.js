// DS Control (TSK-VIMIUM): the extension's end of the channel to DS Control. Not part of upstream Vimium.
//
// Chrome starts DS Control's native messaging host (com.dscontrol.web_bridge) for us; the host forwards frames to
// and from the DS Control app. Requests go to the active tab's frames (content_scripts/ds_gamepad.js), except the
// few that need the tabs API. Messages are described in browser-extension/PROTOCOL.md.
//
// Child frames: reads (elements.list, page.read) fan out to every visible frame and merge into the top frame's
// viewport, under one id space ("<generation>:<n>"); actions on a child frame's id are routed to that frame and
// their geometry translated back. A frame that could not be read is named in `skippedFrames`, a frame whose place
// was guessed in `guessedFrames`; nothing is dropped silently.

import "../lib/ds_gamepad_core.js";

export const HOST_NAME = "com.dscontrol.web_bridge";
export const PROTOCOL_VERSION = 1;

const core = globalThis.DsGamepadCore;
const MAX_LINES = 400;
const MAX_NOTICES = 6;

export function createBridge({ chrome, version, setTimeout = globalThis.setTimeout, log = () => {} }) {
  let port = null;
  let retry = 1000;
  let hintsTab = null; // the tab whose markers are showing
  // tabId -> { generation, nextSeq, handleByLocalKey, topViewport, topFrame, geos,
  //            entries: Map<unifiedId, { frameId, localId, offsetX, offsetY, clip, item }> }
  const subframeByTab = new Map();

  const post = (message) => {
    if (!port) return;
    try {
      port.postMessage(message);
    } catch (error) {
      log(`DS Control: reply not sent, the host went away (${error?.message || error})`); // onDisconnect reconnects
    }
  };
  const hello = () => post({ type: "hello", v: PROTOCOL_VERSION, extension: version });

  const activeTab = async () => {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    return tab ?? null;
  };

  const isRestrictedBrowserUrl = (rawUrl) => {
    if (typeof rawUrl !== "string" || !rawUrl) return false;
    const u = rawUrl.trim().toLowerCase();
    if (/^(chrome|chrome-extension|devtools|edge|brave|vivaldi|opera|chrome-search|view-source):/.test(u)) return true;
    if (u.startsWith("about:") && !u.startsWith("about:blank") && !u.startsWith("about:srcdoc")) return true;
    return /^https?:\/\/(chromewebstore\.google\.com|chrome\.google\.com\/webstore)(\/|$)/.test(u);
  };

  const unavailable = (frameId, tabUrl) => {
    if (frameId !== 0) return "unavailable";
    if (isRestrictedBrowserUrl(tabUrl)) return "restricted-url";
    return typeof tabUrl === "string" && /^(https?|file):/i.test(tabUrl) ? "no-content-script" : "unavailable";
  };

  const toFrame = async (tabId, frameId, command, args, tabUrl = undefined) => {
    try {
      const reply = await chrome.tabs.sendMessage(tabId, { handler: "dsGamepad", command, args }, { frameId });
      return reply || { ok: false, error: unavailable(frameId, tabUrl) };
    } catch (error) {
      // No content script here: restricted browser page, tab opened before extension load/reload, or cross-origin frame.
      return { ok: false, error: unavailable(frameId, tabUrl), detail: String(error?.message || error) };
    }
  };
  const toPage = (tab, command, args) => toFrame(tab.id, 0, command, args, tab.url);

  // MARK: frames

  // The tab's child frames, and the ones that cannot be read.
  const childFrames = async (tabId) => {
    if (typeof chrome.webNavigation?.getAllFrames !== "function") {
      return { frames: [], skipped: [{ frameId: "*", reason: "webNavigation.getAllFrames unavailable" }] };
    }
    let all;
    try {
      all = await chrome.webNavigation.getAllFrames({ tabId });
    } catch (error) {
      return { frames: [], skipped: [{ frameId: "*", reason: `getAllFrames failed: ${error?.message || error}` }] };
    }
    const children = (Array.isArray(all) ? all : []).filter((f) => typeof f?.frameId === "number" && f.frameId > 0);
    return {
      frames: children.filter((f) => !f.errorOccurred),
      skipped: children.filter((f) => f.errorOccurred).map((f) => ({ frameId: f.frameId, url: f.url, reason: "frame failed to load" })),
    };
  };

  const stripHash = (u) => String(u || "").split("#")[0];

  // Where each child frame sits in the top viewport: each parent lists its <iframe> boxes (frames.list) and each
  // child is matched to a box by URL. Returns { geos: [{ frameId, offsetX, offsetY, clip }], skipped, guessed }.
  const frameGeometry = async (tabId, frames, topViewport) => {
    const byParent = new Map();
    for (const f of frames) {
      const pid = typeof f.parentFrameId === "number" && f.parentFrameId >= 0 ? f.parentFrameId : 0;
      if (!byParent.has(pid)) byParent.set(pid, []);
      byParent.get(pid).push(f);
    }
    const out = { geos: [], skipped: [], guessed: [] };
    const walk = async (parentId, parentX, parentY, parentClip, depth) => {
      const kids = byParent.get(parentId) ?? [];
      if (kids.length === 0) return;
      if (depth > 4) {
        out.skipped.push(...kids.map((f) => ({ frameId: f.frameId, url: f.url, reason: "nested deeper than 4 frames" })));
        return;
      }
      const listed = await toFrame(tabId, parentId, "frames.list", {});
      if (!listed.ok) {
        out.skipped.push(...kids.map((f) => ({ frameId: f.frameId, url: f.url, reason: `parent frame unreadable (${listed.error})` })));
        return;
      }
      const slots = (listed.result?.frames ?? []).map((s) => ({ ...s, used: false }));
      for (const child of kids) {
        const url = String(child.url || "");
        let slot = slots.find((s) => !s.used && s.src && s.src === url) ||
          slots.find((s) => !s.used && s.src && stripHash(s.src) === stripHash(url));
        if (!slot) {
          slot = slots.find((s) => !s.used);
          if (slot) out.guessed.push({ frameId: child.frameId, url, reason: "no <iframe> with this URL; placed in the first unmatched box" });
        }
        if (!slot) {
          out.skipped.push({ frameId: child.frameId, url, reason: "no visible <iframe> box for it" });
          continue;
        }
        slot.used = true;
        const offsetX = parentX + slot.rect.left;
        const offsetY = parentY + slot.rect.top;
        const clip = core.intersect(parentClip, { left: offsetX, top: offsetY, width: slot.rect.width, height: slot.rect.height }, 6);
        if (!clip) continue; // scrolled out of view: nothing in it is visible
        out.geos.push({ frameId: child.frameId, offsetX, offsetY, clip });
        await walk(child.frameId, offsetX, offsetY, clip, depth + 1);
      }
    };
    const root = { left: 0, top: 0, width: Math.max(1, topViewport?.width || 1000), height: Math.max(1, topViewport?.height || 800) };
    await walk(0, 0, 0, root, 0);
    return out;
  };

  // The one fan-out reader: send `command` to every visible child frame. Returns { parts: [{ geo, result }],
  // geos, notes } where notes holds `skippedFrames` / `guessedFrames` for the reply (only when non-empty).
  const readChildFrames = async (tab, command, args, topViewport) => {
    const { frames, skipped } = await childFrames(tab.id);
    const geometry = frames.length > 0 ? await frameGeometry(tab.id, frames, topViewport) : { geos: [], skipped: [], guessed: [] };
    skipped.push(...geometry.skipped);
    const parts = [];
    for (const geo of geometry.geos) {
      const reply = await toFrame(tab.id, geo.frameId, command, args);
      if (reply.ok && reply.result) parts.push({ geo, result: reply.result });
      else skipped.push({ frameId: geo.frameId, reason: reply.error || "no reply" });
    }
    const notes = {
      ...(skipped.length > 0 ? { skippedFrames: skipped } : {}),
      ...(geometry.guessed.length > 0 ? { guessedFrames: geometry.guessed } : {}),
    };
    return { parts, geos: geometry.geos, notes };
  };

  // A child frame's item in top-viewport coordinates, or null when it is clipped out of view.
  const shiftItem = (item, binding, { keepClipped = false } = {}) => {
    const r = item.rect || binding.item?.rect || { left: 0, top: 0, width: 16, height: 16 };
    const shifted = { left: r.left + binding.offsetX, top: r.top + binding.offsetY, width: r.width, height: r.height };
    const rect = core.intersect(binding.clip, shifted, 6) || (keepClipped ? shifted : null);
    if (!rect) return null;
    return {
      ...item,
      id: binding.item?.id ?? item.id,
      ...(typeof item.nodeId === "number" ? { nodeId: binding.frameId * 1000000 + item.nodeId } : {}),
      rect,
    };
  };

  const readElements = async (tab, args) => {
    const top = await toPage(tab, "elements.list", args);
    if (!top.ok || !top.result) return top;
    const generation = top.result.generation ?? 1;
    const { parts, geos, notes } = await readChildFrames(tab, "elements.list", { refresh: Boolean(args?.refresh) }, top.result.viewport);
    const prev = subframeByTab.get(tab.id);
    const sameEpoch = prev?.generation === generation;
    const handleByLocalKey = sameEpoch ? new Map(prev.handleByLocalKey) : new Map();
    const topItems = top.result.items || [];
    // The top frame's scroll areas share the id space: a child frame's element never gets one of their ids.
    const usedIds = new Set([...topItems, ...(top.result.scrollAreas || [])].map((i) => i.id));
    let seq = Math.max(topItems.length, sameEpoch ? prev.nextSeq : 0);
    const items = [...topItems];
    const notices = [...(top.result.notices || [])];
    const entries = new Map();
    let domMutating = Boolean(top.result.domMutating);
    for (const { geo, result } of parts) {
      domMutating ||= Boolean(result.domMutating);
      for (const n of result.notices || []) if (n && !notices.includes(n) && notices.length < MAX_NOTICES) notices.push(n);
      for (const raw of result.items || []) {
        const localKey = `${geo.frameId}:${raw.id}`;
        let id = handleByLocalKey.get(localKey);
        if (!id || usedIds.has(id)) {
          while (usedIds.has(`${generation}:${seq}`)) seq += 1;
          id = `${generation}:${seq++}`;
          handleByLocalKey.set(localKey, id);
        }
        usedIds.add(id);
        const item = shiftItem(raw, { ...geo, item: { id } });
        if (!item) continue;
        items.push(item);
        entries.set(id, { ...geo, localId: raw.id, item });
      }
    }
    subframeByTab.set(tab.id, {
      generation, nextSeq: seq, handleByLocalKey, entries, geos,
      topViewport: top.result.viewport, topFrame: top.result.frame,
    });
    return { ok: true, result: { ...top.result, items, notices, domMutating, ...notes } };
  };

  const readText = async (tab, args) => {
    const top = await toPage(tab, "page.read", args);
    if (!top.ok || !top.result) return top;
    const viewport = top.result.viewport ?? subframeByTab.get(tab.id)?.topViewport;
    const { parts, notes } = await readChildFrames(tab, "page.read", {}, viewport);
    const lines = [...(top.result.lines || [])];
    for (const line of parts.flatMap((p) => p.result.lines || [])) {
      if (lines.length >= MAX_LINES) break;
      const prev = lines[lines.length - 1];
      if (!prev || prev.text !== line.text || prev.inPanel !== line.inPanel) lines.push(line);
    }
    // Canvases that take typing (a drawn terminal or editor), in every frame.
    const canvasAreas = [top, ...parts].reduce((sum, p) => sum + (p.result?.canvasAreas || 0), 0);
    return { ok: true, result: { ...top.result, lines, totalLines: lines.length, ...(canvasAreas > 0 ? { canvasAreas } : {}), ...notes } };
  };

  // MARK: routing by id

  const bindingFor = (tabId, id) => (id != null ? subframeByTab.get(tabId)?.entries.get(id) ?? null : null);

  // The top frame's window geometry, for screen points inside child frames (one page.status only when not known).
  const topFrameOf = async (tab) => {
    const state = subframeByTab.get(tab.id);
    if (state?.topFrame) return state.topFrame;
    const status = await toPage(tab, "page.status", {});
    if (state && status.ok) state.topFrame = status.result?.frame;
    return status.result?.frame ?? null;
  };

  // A child frame's reply in top-frame terms: items, the click point (refused when the point is outside the
  // frame's visible part) and the viewport.
  const translateReply = async (tab, reply, binding) => {
    if (!reply.ok || !reply.result) return reply;
    const r = reply.result;
    const out = { ...r };
    for (const key of ["activated", "selected", "item"]) if (r[key]) out[key] = shiftItem(r[key], binding, { keepClipped: true });
    if (r.rect) out.rect = shiftItem({ rect: r.rect }, binding, { keepClipped: true }).rect;
    if (r.viewportPoint) {
      const point = { x: r.viewportPoint.x + binding.offsetX, y: r.viewportPoint.y + binding.offsetY };
      const c = binding.clip;
      if (point.x < c.left || point.y < c.top || point.x >= c.left + c.width || point.y >= c.top + c.height) {
        return { ok: false, error: "offscreen", frameClipped: true }; // outside the child frame's visible part
      }
      out.viewportPoint = point;
      out.realClick = core.screenPoint(point, await topFrameOf(tab));
    }
    const topViewport = subframeByTab.get(tab.id)?.topViewport;
    if (topViewport) out.viewport = topViewport;
    return { ...reply, result: out };
  };

  const toBound = async (tab, binding, command, args, { closeTop = !args?.keepOverlay } = {}) => {
    if (closeTop) await toPage(tab, "hints.close", {});
    const reply = await toFrame(tab.id, binding.frameId, command, { ...args, id: binding.localId, keepOverlay: false });
    return translateReply(tab, reply, binding);
  };

  // Commands on one element: a child frame's id goes to its frame; otherwise the top frame answers, and when its
  // selection is a child frame's element (`externalId`) the command goes on to that frame.
  const routed = (command, { closeTop } = {}) => async (tab, args) => {
    const options = closeTop === false ? { closeTop: false } : undefined;
    const direct = bindingFor(tab.id, args?.id);
    if (direct) return toBound(tab, direct, command, args, options);
    const top = await toPage(tab, command, args);
    const externalId = top.ok ? top.result?.externalId : null;
    if (externalId == null) return top;
    const binding = bindingFor(tab.id, externalId);
    return binding ? toBound(tab, binding, command, args, { closeTop: false }) : { ok: false, error: "stale-id" };
  };

  const pageCommands = {
    "elements.list": readElements,
    "page.read": readText,

    async "hints.open"(tab, args) {
      const allowEmpty = args?.allowEmpty === true && Array.isArray(args?.onlyIds) && args.onlyIds.length === 0;
      if (allowEmpty) return toPage(tab, "hints.open", args);
      if (!subframeByTab.has(tab.id) || (!args?.keepGeneration && !Array.isArray(args?.onlyIds))) {
        const listed = await readElements(tab, { refresh: !args?.keepGeneration });
        if (!listed.ok) return listed;
      }
      const externalItems = Array.from(subframeByTab.get(tab.id)?.entries.values() ?? [], (b) => b.item);
      return toPage(tab, "hints.open", externalItems.length > 0 ? { ...args, externalItems } : args);
    },

    "hints.activate": routed("hints.activate"),
    "element.locate": routed("element.locate", { closeTop: false }),
    "element.resolve": routed("element.resolve", { closeTop: false }),

    // `in` naming a child frame's element scrolls the box around it in that frame.
    async "page.scroll"(tab, args) {
      const binding = bindingFor(tab.id, args?.in);
      if (!binding) return toPage(tab, "page.scroll", args);
      return toFrame(tab.id, binding.frameId, "page.scroll", { ...args, in: binding.localId });
    },

    async "element.input"(tab, args) {
      const direct = bindingFor(tab.id, args?.id);
      if (direct) return toBound(tab, direct, "element.input", args);
      const top = await toPage(tab, "element.input", args);
      if (top.ok || top.error !== "no-focused-input" || args?.id != null) return top;
      // The focused field may be inside a child frame: ask each visible frame in turn.
      let geos = subframeByTab.get(tab.id)?.geos;
      if (!geos) {
        const status = await toPage(tab, "page.status", {});
        const { frames } = await childFrames(tab.id);
        geos = (await frameGeometry(tab.id, frames, status.result?.viewport)).geos;
      }
      for (const geo of geos) {
        const reply = await toFrame(tab.id, geo.frameId, "element.input", args);
        if (reply.ok) return translateReply(tab, reply, { ...geo, item: reply.result?.activated });
      }
      return top;
    },
  };

  const dispatchPageCommand = async (tab, command, args) => {
    if (isRestrictedBrowserUrl(tab.url)) return { ok: false, error: "restricted-url" };
    const handler = pageCommands[command];
    return handler ? handler(tab, args) : toPage(tab, command, args);
  };

  const closeHints = async () => {
    if (hintsTab == null) return;
    const tabId = hintsTab;
    hintsTab = null;
    await toFrame(tabId, 0, "hints.close", {});
  };

  const handlers = {
    async "tab.select"({ offset = 1, color }) {
      const tab = await activeTab();
      if (!tab) return { ok: false, error: "no-tab" };
      const tabs = await chrome.tabs.query({ windowId: tab.windowId });
      const target = tabs.find((t) => t.index === tab.index + offset);
      if (!target) return { ok: true, result: { count: 0, moved: false } };
      await closeHints();
      await chrome.tabs.update(target.id, { active: true });
      const reply = await toFrame(target.id, 0, "hints.open", color ? { color } : {});
      if (reply.ok && reply.result?.count > 0) hintsTab = target.id;
      // A tab without markers (chrome:// or empty) still counts as moved: the layer stays open for the next press.
      return { ok: true, result: { ...(reply.ok ? reply.result : { count: 0 }), moved: true, tabMoved: true } };
    },

    async "history.go"({ delta = -1 }) {
      const tab = await activeTab();
      if (!tab) return { ok: false, error: "no-tab" };
      await closeHints();
      if (delta < 0) await chrome.tabs.goBack(tab.id);
      else await chrome.tabs.goForward(tab.id);
      return { ok: true, result: {} };
    },
  };

  const stampsTabId = new Set(["page.status", "elements.list", "page.read"]);

  const handle = async (message) => {
    const { id, command, args } = message;
    let reply;
    try {
      if (handlers[command]) {
        reply = await handlers[command](args || {});
      } else {
        const tab = await activeTab();
        if (!tab) reply = { ok: false, error: "no-tab" };
        else if (args?.expectedTabId != null && tab.id !== args.expectedTabId) {
          reply = { ok: false, error: "tab-changed" };
        } else {
          reply = await dispatchPageCommand(tab, command, args || {});
          if (reply.ok && reply.result && typeof reply.result === "object" && stampsTabId.has(command)) {
            reply = { ...reply, result: { ...reply.result, tabId: tab.id } };
          }
          if (reply.ok && command === "hints.open") hintsTab = reply.result?.count > 0 ? tab.id : null;
          if (reply.ok && command === "hints.close") hintsTab = null;
          if (reply.ok && command === "hints.activate") {
            if (reply.result?.openInNewTab) {
              await chrome.tabs.create({ url: reply.result.openInNewTab, index: tab.index + 1, openerTabId: tab.id, active: false });
            } else if (!args?.keepOverlay) {
              hintsTab = null;
            }
          }
        }
      }
    } catch (error) {
      reply = { ok: false, error: String(error?.message || error) };
    }
    post({ type: "reply", id, ...reply });
  };

  const onHost = (message) => {
    switch (message?.type) {
      case "host.connected":
        hello();
        break;
      case "host.disconnected":
        // The app went away: whatever is showing would never close otherwise.
        closeHints();
        break;
      case "request":
        handle(message);
        break;
      default:
        break; // newer messages are ignored
    }
  };

  const connect = () => {
    try {
      port = chrome.runtime.connectNative(HOST_NAME);
    } catch (error) {
      log(`DS Control: cannot start the native host (${error})`);
      port = null;
      setTimeout(connect, retry);
      retry = Math.min(retry * 2, 30000);
      return;
    }
    port.onMessage.addListener((message) => {
      retry = 1000;
      onHost(message);
    });
    port.onDisconnect.addListener(() => {
      log(`DS Control: native host gone (${chrome.runtime.lastError?.message ?? "closed"})`);
      port = null;
      closeHints();
      setTimeout(connect, retry);
      retry = Math.min(retry * 2, 30000);
    });
    hello();
  };

  // Page → DS Control: events from ds_gamepad.js, only from the tab that shows the markers.
  const onPageMessage = (request, sender) => {
    if (request?.handler !== "dsGamepadEvent") return false;
    if (sender?.tab?.id !== hintsTab) return false;
    if (request.event === "hints.closed") hintsTab = null;
    post({ type: "event", event: request.event, data: request.data ?? {} });
    return false;
  };

  // Another tab came to the front by mouse or keyboard: the markers go, and DS Control closes its layer.
  const onActivated = ({ tabId }) => {
    if (hintsTab == null || tabId === hintsTab) return;
    closeHints();
    post({ type: "event", event: "hints.closed", data: { reason: "tab-changed" } });
  };

  return {
    start() {
      chrome.runtime.onMessage.addListener(onPageMessage);
      chrome.tabs.onActivated.addListener(onActivated);
      connect();
    },
    // For tests.
    onHost,
    onPageMessage,
    onActivated,
    get hintsTab() { return hintsTab; },
    get connected() { return port != null; },
  };
}

if (globalThis.chrome?.runtime?.connectNative && !globalThis.dsBridgeTesting) {
  createBridge({ chrome, version: chrome.runtime.getManifest().version, log: (m) => console.log(m) }).start();
}
