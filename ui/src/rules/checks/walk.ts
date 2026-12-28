// UI-0.6.1 · 手柄走查：用手柄的导航事件（和 Swift 发来的一样，不用键盘和鼠标）把一页里的东西都做一遍，在真浏览器里跑。
// 每一站都要走得到；每一站按 ✕（有「更多」的再按 Options）以后，焦点都要还在、看得见；打开的每一层（下拉、菜单、浮层、
// 抽屉、弹窗、里面一层）都要走得到里面的每一站，○ 退得出来，焦点回到打开它的那一站；下拉要真的能换一个选项。
// 跑法：`npm run checks`（ui/scripts/checks.mjs），只跑手柄走查：`npm run checks -- --walk`。
import { focusableSelector, isDisabled, isField, isTextField, kindOf, tabBarOf } from '../../pad/controls'
import { canStop } from '../../pad/engine'
import type { PadKey } from '../../contracts'

export interface WalkItem { at: string; why: string }
export interface WalkReport { stops: number; layers: number; pressed: number; items: WalkItem[] }
type Receive = (message: unknown) => void

const wait = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms))
/** Two frames: the engine puts the focus somewhere a frame after a press, and React draws after that. */
const drawn = () => new Promise<void>(resolve => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(resolve))))
/** Lets React draw what a press changed, without waiting for a frame. */
const turn = () => new Promise<void>(resolve => { const { port1, port2 } = new MessageChannel(); port1.onmessage = () => { port1.close(); resolve() }; port2.postMessage(null) })
/** Frames come at once while it walks: hundreds of presses, each waiting for two, would take minutes on a slow screen. */
function quickFrames(): () => void {
  const real = window.requestAnimationFrame, stop = window.cancelAnimationFrame
  window.requestAnimationFrame = run => window.setTimeout(() => run(performance.now()), 4)
  window.cancelAnimationFrame = id => { clearTimeout(id); stop.call(window, id) }
  return () => { window.requestAnimationFrame = real; window.cancelAnimationFrame = stop }
}
/** Scrolls arrive at once: a press never meets a page still gliding to where the last one sent it. */
function quickScrolls(): () => void {
  const real = Element.prototype.scrollIntoView
  Element.prototype.scrollIntoView = function (how) { real.call(this, typeof how === 'object' ? { ...how, behavior: 'instant' } : how) }
  return () => { Element.prototype.scrollIntoView = real }
}
/** The copy buttons are pressed too, and what the person has on their clipboard stays there. */
function ownClipboard(): () => void {
  const own = { writeText: { configurable: true, value: async () => undefined } }, real = Object.getOwnPropertyDescriptor(navigator, 'clipboard')
  Object.defineProperty(navigator, 'clipboard', { configurable: true, value: Object.create(null, own) })
  return () => { if (real) Object.defineProperty(navigator, 'clipboard', real); else delete (navigator as { clipboard?: unknown }).clipboard }
}
const squash = (text: string, length = 24) => text.replace(/\s+/g, ' ').trim().slice(0, length)

const nameOf = (element: Element) => squash(element.getAttribute('aria-label') || (element.getAttribute('aria-labelledby') ?? '').split(/\s+/).filter(Boolean).map(id => document.getElementById(id)?.textContent ?? '').join(' ')
  || element.textContent || element.getAttribute('title') || (element as HTMLInputElement).placeholder || element.className.toString())
/** What finds the same control again after the page drew it anew: its setting, its role and its name (digits left out: they count). */
const keyOf = (element: Element) => [element.closest('[data-setting]')?.getAttribute('data-setting') ?? '', element.getAttribute('role') ?? element.tagName.toLowerCase(), (element.getAttribute('role') === 'combobox' || element.getAttribute('aria-label') ? element.getAttribute('aria-label') ?? '' : nameOf(element)).replace(/\d+/g, '#')].join('|')

const opposite = { up: 'down', down: 'up', left: 'right', right: 'left' } as const
/** Settings whose choice starts the page over (the language): walked to, not pressed. */
const restarts = new Set(['appearance.language'])
/** Controls that are one sort of thing: the same block, in the same place. */
const sortOf = (element: Element | null) => element ? [element.tagName, element.getAttribute('role') ?? '', element.className.toString(), element.parentElement?.className.toString() ?? ''].join('|') : ''

/** The layer the controller is locked in, or the one open inside the page (a popover, a setting's inner layer); null: the page itself. */
function layer(): HTMLElement | null {
  const menu = document.querySelector<HTMLElement>('[data-pad-menu]') ?? [...document.querySelectorAll<HTMLElement>('[role="menu"]')].filter(canStop).at(-1)
  if (menu) return menu
  const at = document.activeElement, inner = at?.closest<HTMLElement>('[data-pad-escape]') ?? [...document.querySelectorAll<HTMLElement>('[data-pad-layer]')].filter(canStop).at(-1)
  const dialog = [...document.querySelectorAll<HTMLElement>('dialog[open], [role="dialog"][aria-modal="true"]')].filter(element => element.tagName === 'DIALOG' || canStop(element)).at(-1)
  return inner && (!dialog || dialog.contains(inner)) ? inner : dialog ?? null
}
const page = () => { const shown = document.querySelector<HTMLElement>('[data-pad-page]'); return shown?.querySelector<HTMLElement>('[data-pad-section]:not([hidden])') ?? shown }
const place = () => [...document.querySelectorAll('[role="tab"][aria-selected="true"]')].filter(tab => tabBarOf(tab)).map(nameOf).join(' › ')

/** Where the controller stands: the engine's own mark (a disabled control has no browser focus), else the focus. */
function standing(): HTMLElement | null {
  const marked = [...document.querySelectorAll<HTMLElement>('[data-pad-focus]')].find(element => !element.closest('[inert], [aria-hidden="true"]'))
  const active = document.activeElement
  return marked ?? (active instanceof HTMLElement && active !== document.body ? active : null)
}
const stopsIn = (root: ParentNode) => [...root.querySelectorAll<HTMLElement>(focusableSelector)]
  .filter(element => canStop(element) && !tabBarOf(element) && !element.parentElement?.closest('[data-pad-group]'))

/** The look the focus gives a control: gone when the mark goes. Colours are compared, not judged (the shape scan does that). */
const looks = ['backgroundColor', 'backgroundImage', 'color', 'boxShadow', 'outlineStyle', 'outlineColor', 'outlineWidth', 'filter', 'transform', 'clipPath', 'borderTopColor', 'borderBottomColor', 'textDecorationLine', 'opacity', 'content', 'visibility'] as const
function look(element: HTMLElement): string {
  const of = (style: CSSStyleDeclaration) => looks.map(name => style[name]).join(';')
  const parts = [element, ...element.querySelectorAll<HTMLElement>('*')].slice(0, 12)
  // Nothing drawn on what is see-through is seen (a slider laid over a picture).
  const unseen = (part: HTMLElement) => getComputedStyle(element).opacity === '0'
  return [...parts.map(part => unseen(part) ? '' : of(getComputedStyle(part))),
    ...unseen(element) ? [] : [of(getComputedStyle(element, '::before')), of(getComputedStyle(element, '::after'))]].join('|')
}
/** `plain`: how it looked before the controller came to it (a page may draw the focus itself: the wheel's slots). */
function lit(element: HTMLElement, plain: string | undefined): boolean {
  if (element.matches('[data-pad-figure]') || plain !== undefined && look(element) !== plain) return true   // the 3D model lights the part it is on
  if (!element.hasAttribute('data-pad-focus')) return false
  // A box written in inside a drawn frame has no ring: the caret in it is the focus (`data-pad-frame`, refit.css).
  if (element.parentElement?.closest('[data-pad-frame]')) return document.activeElement === element
  const value = element.getAttribute('data-pad-focus')!, held = look(element)
  element.removeAttribute('data-pad-focus')
  const bare = look(element)
  element.setAttribute('data-pad-focus', value)
  return held !== bare
}

/** What lies over the middle of a control: a row pinned at the edge of a scroll area, a bar. Null: nothing does. */
function over(element: HTMLElement): Element | null {
  const box = element.getBoundingClientRect(), x = box.left + box.width / 2, y = box.top + box.height / 2
  const top = document.elementFromPoint(x, y)
  return !top || element.contains(top) || top.contains(element) || !top.closest('.b-action-row, .b-list-detail-foot, .top-bar, .b-tabbar') ? null : top
}

export async function walk(receive: Receive): Promise<WalkReport> {
  const report: WalkReport = { stops: 0, layers: 0, pressed: 0, items: [] }
  const found = new Set<string>(), problem = (at: string, why: string) => { if (!found.has(at + why)) { found.add(at + why); report.items.push({ at, why }) } }
  const send = (type: string, payload: object) => receive({ version: 1, type, payload })
  /** One press, and everything it sets off. */
  const press = async (key: PadKey) => { send('pad', { key, repeat: false }); await drawn() }
  /** A direction moves the browser's focus at once; only the mark on a disabled control has to be drawn first. */
  const step = async (key: PadKey) => {
    const was = standing()
    send('pad', { key, repeat: false })
    await turn()
    const active = document.activeElement
    // The Options menu (Radix) moves its own focus a moment later.
    if (active instanceof HTMLElement && active !== document.body && kindOf(active) !== 'menuitem') return active
    await drawn()
    // On a disabled one the browser has no focus and the mark says where it is: on a busy machine it is drawn later.
    for (let i = 0; i < 10 && document.activeElement === document.body && standing() === was; i++) await wait(12)
    return standing()
  }
  /** Until a layer that closes is gone and one that opens has stopped moving (a list filled a moment later included). */
  const settle = async () => {
    await drawn()
    const spots = () => stopsIn(layer() ?? document.body).slice(0, 40).map(stop => { const box = stop.getBoundingClientRect(); return `${Math.round(box.left)},${Math.round(box.top)}` }).join(' ')
    for (let i = 0, was = ''; i < 25; i++) { const now = document.querySelector('[data-closing]') ? '' : spots(); if (now && now === was) return; was = now; await wait(12) }
  }
  // Colours without their fades, or the look right after a mark goes is still the marked one.
  const still = Object.assign(document.createElement('style'), { textContent: '*, *::before, *::after { transition: none !important; animation: none !important; }' })
  document.head.append(still)
  const slow = quickFrames(), glide = quickScrolls(), copies = ownClipboard()
  send('padMode', { active: true, surface: 'window', swapConfirm: false })
  const here = place()

  /** The directions that walk from a control, the one it was reached by first. ← → on a value row or a tab bar change something instead (a number or a slider only once it is picked up with ✕). */
  const keysOf = (element: HTMLElement, first?: PadKey): PadKey[] => {
    const all: PadKey[] = ['value', 'tab'].includes(kindOf(element)) ? ['down', 'up'] : ['down', 'right', 'up', 'left']
    return first && all.includes(first) ? [first, ...all.filter(key => key !== first)] : all
  }
  /** How often each kind of layer (the same blocks in it) was walked: the second is walked too, more would say the same. */
  const kinds = new Map<string, number>()
  const seenBefore = () => { const kind = [...new Set(stopsIn(layer() ?? document.body).map(sortOf))].sort().join('\n'), times = kinds.get(kind) ?? 0; kinds.set(kind, times + 1); return times >= 2 }

  /** Every stop of `root` the directions reach from where the controller stands now. */
  const reach = async (root: () => HTMLElement | null, name: string) => {
    const area = root(), start = standing()
    if (!area) return
    const stops = stopsIn(area).filter(element => element !== area && !element.matches('.b-layer-back'))   // the way back is ○
    if (!stops.length) return
    if (!start || !area.contains(start)) { problem(name, `打开以后焦点不在里面${start ? `（在「${nameOf(start)}」）` : '（没有焦点）'}`); return }
    const from = new Map<HTMLElement, { via: HTMLElement; key: PadKey } | null>([[start, null]]), queue = [start]
    const left = new Set(stops.filter(stop => stop !== start && !isDisabled(stop)))
    const looked = new Map<string, number>(), plain = new Map(stops.length < 80 ? stops.filter(stop => stop !== start).map(stop => [stop, look(stop)]) : [])
    /** The first few of each sort must look focused while the controller is on them. */
    const seen = async (at: HTMLElement) => {
      const sort = sortOf(at), times = looked.get(sort) ?? 0
      looked.set(sort, times + 1)
      if (times > 1) return
      await drawn()
      if (standing() === at && !lit(at, plain.get(at))) problem(name, `走到「${nameOf(at)}」时看不出焦点在它上面`)
      const above = standing() === at ? over(at) : null
      if (above) problem(name, `走到「${nameOf(at)}」时它被「${nameOf(above)}」盖住`)
    }
    /** Back to a stop already reached: the browser's focus, or for a disabled one the step that led there. */
    const go = async (element: HTMLElement): Promise<void> => {
      const way = from.get(element)
      if (isDisabled(element) && way) { await go(way.via); await step(way.key); return }
      // It began on a disabled one (what was picked waits for the controller): from the first that is not, back the way it came.
      const next = isDisabled(element) && [...from.keys()].find(other => !isDisabled(other))
      if (next) {
        let link = from.get(next)
        while (link && link.via !== element) link = from.get(link.via)
        await go(next)
        for (let i = 0; link && i < 12 && standing() !== element; i++) await step(opposite[link.key as keyof typeof opposite])
        return
      }
      if (document.activeElement === element) return
      element.scrollIntoView({ block: 'nearest', inline: 'nearest' }); element.focus({ preventScroll: true })
    }
    // On in one direction as long as it finds something new, then back to where another is still untried.
    const untried = new Map<HTMLElement, PadKey[]>()
    while (queue.length && left.size) {
      const at = queue.at(-1)!, keys = untried.get(at) ?? keysOf(at, from.get(at)?.key)
      untried.set(at, keys)
      const key = keys.shift()
      if (!key || !at.isConnected) { queue.pop(); continue }
      await go(at)
      const next = await step(key)
      if (!next || from.has(next) || !area.contains(next)) continue
      from.set(next, { via: at, key }); left.delete(next); queue.push(next)
      await seen(next)
      // Two dozen of one sort reached (three hundred symbols in a grid): the rest of them are taken as reached too.
      const sort = sortOf(next)
      if (looked.get(sort) === 24) for (const stop of left) if (sortOf(stop) === sort) left.delete(stop)
    }
    for (const stop of left) if (stop.isConnected && canStop(stop)) problem(name, `方向键走不到「${nameOf(stop)}」`)
    // The first one last: only now is it known how it looks without the controller on it.
    if (standing() !== start) plain.set(start, look(start))
    await go(start); await drawn(); await seen(start)
  }

  const again = (key: string, nth: number) => stopsIn(layer() ?? page() ?? document).filter(element => keyOf(element) === key)[nth] ?? stopsIn(layer() ?? page() ?? document).find(element => keyOf(element) === key) ?? null
  /** The layers open under the one being walked, by name: a press that ends in one of them closed something, it opened nothing. */
  const under: string[] = []
  /** ○ until `layer()` is `before` again; false when it does not get there. */
  const leave = async (before: HTMLElement | null, keyBefore: string | null) => {
    // One it lies over will do too: a list of Apps gives way to the App picked in it.
    const same = () => { const now = layer(); return now === before || (!!now && !!before && keyBefore !== null && (keyOf(now) === keyBefore || under.includes(keyOf(now)))) }
    for (let i = 0; i < 4 && !same(); i++) { await press('back'); await settle() }
    return same()
  }

  /** Presses `key` on a stop and looks at what came of it. */
  const operate = async (stop: HTMLElement, key: 'confirm' | 'options', depth: number, path: string, ready: () => Promise<boolean>) => {
    const name = `${path}「${nameOf(stop)}」`, id = keyOf(stop), before = layer(), beforeKey = before && keyOf(before)
    const nth = stopsIn(before ?? page() ?? document).filter(element => keyOf(element) === id).indexOf(stop)
    const kind = kindOf(stop)
    if (kind === 'value' && stop.dataset.padAdjust !== 'type' && key === 'confirm') { stop.focus({ preventScroll: true }); await press(key); if (!standing()) problem(name, '按 ✕ 以后焦点没了'); return }
    stop.focus({ preventScroll: true })
    if (standing() !== stop) await drawn()
    // Still in a box that an earlier press opened: every later press would go into it, and nothing would be looked at.
    if (standing() !== stop) { problem(name, `站不上去，焦点留在${standing() ? `「${nameOf(standing()!)}」` : '别处'}`); return }
    await press(key); await settle(); report.pressed++
    // A box: what is typed in it is not walked; ○ gives it up and stays on it.
    if (key === 'confirm' && (stop.dataset.padAdjust === 'type' || isField(stop) || isTextField(stop))) { await press('back'); await settle(); if (!standing()) problem(name, '○ 退出输入以后焦点没了'); return }
    if (place() !== here) { await home(); return }
    // It opened a box to write in (a new tag, a new name): ○ gives it up, as in a box one pressed ✕ on.
    const box = standing()
    if (box && box !== stop && isTextField(box) && layer() === before) { await press('back'); await settle(); if (!standing()) problem(name, '○ 退出输入以后焦点没了'); return }
    const now = layer()
    const opened = now !== before && !(now && (keyOf(now) === beforeKey || under.includes(keyOf(now))))
    if (!opened) {
      const at = standing()
      if (!at || !at.isConnected) problem(name, `按 ${key === 'confirm' ? '✕' : 'Options'} 以后焦点没了`)
      else if (now && !now.contains(at)) problem(name, `按 ${key === 'confirm' ? '✕' : 'Options'} 以后焦点跑到了打开着的一层外面`)
      if (kind === 'group') { await press('back'); await settle() }
      else if (stop.hasAttribute('data-pad-hold')) { await press('back'); await settle() }
      return
    }
    if (!now) return   // it closed the layer it is in
    report.layers++
    const what = key === 'options' ? `${name} › 更多` : name
    const known = seenBefore()
    if (!known) await reach(layer, what)
    else if (!standing() || !now.contains(standing())) problem(what, '打开以后焦点不在里面')
    if (kind === 'select' && key === 'confirm') { await choose(what, stop, id, nth); return }
    if (beforeKey !== null) under.push(beforeKey)
    if (depth < 2 && !known) await each(depth + 1, `${what} › `, async () => {
      if (layer() === now || (layer() && keyOf(layer()!) === keyOf(now))) return true
      // Something inside closed it (or led to another page): open it again the same way, from the layers around it on.
      if (!await ready()) return false
      const opener = again(id, nth)
      if (!opener) return false
      opener.focus({ preventScroll: true }); await press(key); await settle()
      return !!layer() && layer() !== before
    })
    if (beforeKey !== null) under.pop()
    if (place() !== here) { await home(); return }
    const open = layer()
    if (!open || open === before || beforeKey !== null && keyOf(open) === beforeKey) return
    if (!await leave(before, beforeKey)) { problem(what, '按 ○ 退不出来'); await home(); return }
    const back = standing()
    if (!back) problem(what, '○ 退出以后焦点没了')
    else if (back !== stop && again(id, nth) && keyOf(back) !== id && !isDisabled(again(id, nth)!)) problem(what, `○ 退出以后焦点不在打开它的地方，在「${nameOf(back)}」`)
  }
  /** Inside an open list: another choice, with the controller alone. */
  const choose = async (name: string, stop: HTMLElement, id: string, nth: number) => {
    const list = layer()
    const options = [...list?.querySelectorAll<HTMLElement>('[role="option"]') ?? []], free = options.filter(option => !isDisabled(option))
    if (free.length < 2) { await press('back'); await settle(); return }
    const start = free.findIndex(option => option === standing()), up = start === free.length - 1
    let at: HTMLElement | null = null
    for (let i = 0; i < options.length; i++) { await press(up ? 'up' : 'down'); at = standing(); if (at && at !== free[start] && !isDisabled(at)) break }
    if (!at || at === free[start] || !free.includes(at)) { problem(name, '下拉打开以后换不到别的选项'); await press('back'); await settle(); return }
    const wanted = nameOf(at)
    await press('confirm'); await settle()
    if (layer() === list) { problem(name, `按 ✕ 选「${wanted}」没有选上`); await press('back'); await settle(); return }
    if (layer() || place() !== here) return   // the choice asks something more
    const back = standing()
    if (!back) problem(name, `选了「${wanted}」以后焦点没了`)
    else if (back !== stop && again(id, nth) && keyOf(back) !== id) problem(name, `选了「${wanted}」以后焦点不在原来的下拉上，在「${nameOf(back)}」`)
  }
  /** Back to the page being checked, whatever a press led to. */
  const home = async () => {
    for (let i = 0; i < 6 && layer(); i++) { await press('back'); await settle() }
    const [top, section] = here.split(' › ')
    const go = async (bar: string, name: string | undefined) => { const tab = [...document.querySelectorAll<HTMLElement>(`${bar} [role="tab"]`)].find(tab => nameOf(tab) === name); if (tab && tab.getAttribute('aria-selected') !== 'true') { tab.focus(); tab.click(); await wait(400); await settle() } }
    await go('[data-pad-tabs]', top); await go('[data-pad-sections]', section)
  }
  /** What the page has shown so far, by control and by sort. */
  const shown = new Set<string>(), sorts = new Set<string>()
  const news = () => {
    const fresh = stopsIn(page() ?? document).filter(element => !isDisabled(element) && !shown.has(keyOf(element))), kind = fresh.some(element => !sorts.has(sortOf(element)))
    for (const element of fresh) { shown.add(keyOf(element)); sorts.add(sortOf(element)) }
    return kind ? fresh.map(keyOf) : []
  }
  /** A press brought something new into the page itself (what a row opens beside its list, a form in place of a text): walked and
   * pressed as a layer is. `ready` puts the page back as it was before that press. */
  const beside = async (key: string, nth: number, depth: number, name: string, ready: () => Promise<boolean>) => {
    const fresh = news()
    if (!fresh.length) return
    report.layers++
    if (page()?.contains(standing())) await reach(page, name)
    await each(depth + 1, `${name} › `, async () => {
      const here = () => !layer() && fresh.some(one => again(one, 0))
      if (here() || !await ready() || here()) return true
      const opener = again(key, nth)
      if (!opener || isDisabled(opener)) return false
      opener.focus({ preventScroll: true }); await press('confirm'); await settle()
      return here()
    }, fresh)
  }
  /** Every stop of the open layer (or the page), one by one, or those in `only`. `ready`: puts the layer back when a press closed it. */
  const each = async (depth: number, path: string, ready: () => Promise<boolean>, only?: string[]) => {
    const root = () => layer() ?? page()
    const list = only ?? stopsIn(root() ?? document).filter(element => !isDisabled(element)).map(element => keyOf(element)), inPage = !layer()
    const counts = new Map<string, number>(), alike = new Map<string, number>()
    for (const key of list) {
      const nth = counts.get(key) ?? 0; counts.set(key, nth + 1)
      // Of a long list of the same thing (two dozen keys on a page, a hundred actions to pick from) the first few say what
      // the others would.
      const sort = sortOf(again(key, nth)), seen = alike.get(sort) ?? 0
      alike.set(sort, seen + 1)
      if (seen >= (depth ? 2 : 6)) continue
      if (!await ready()) return
      const stop = again(key, nth)
      if (!stop || isDisabled(stop)) continue
      // The way back out is what ○ does; the text it goes to is left alone too.
      if (stop.matches('.b-layer-back, a[href]') || restarts.has(stop.closest('[data-setting]')?.getAttribute('data-setting') ?? '')) continue
      if (kindOf(stop) === 'menuitem' || kindOf(stop) === 'option') continue   // its action belongs to the row it came from
      const name = `${path}「${nameOf(stop)}」`
      await operate(stop, 'confirm', depth, path, ready)
      if (inPage && depth < 3 && !layer() && place() === here) await beside(key, nth, depth, name, ready)
      if (stop.closest('[data-pad-options]') && depth === 0) { if (!await ready()) return; const row = again(key, nth); if (row && !isDisabled(row)) await operate(row, 'options', depth, path, ready) }
    }
  }

  try {
    const tab = [...document.querySelectorAll<HTMLElement>('[data-pad-tabs] [role="tab"][aria-selected="true"]')][0]
    tab?.focus()
    await press('down'); await press('down')
    report.stops = stopsIn(page() ?? document).length
    if (report.stops) { if (!page()?.contains(standing())) stopsIn(page()!).find(element => !isDisabled(element))?.focus(); await drawn(); await reach(page, '整页') }
    news()
    await each(0, '', async () => { if (place() !== here || layer()) await home(); return place() === here && !layer() })
  } finally { still.remove(); slow(); glide(); copies() }
  return report
}
