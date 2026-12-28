// ST-15 · 共享回归：任何一页都能调用的手柄、键盘、读屏、音圈检查。
// 一页的测试这样用：
//
//   const rig = await mountApp()                    // 真 App、真桥、真焦点引擎；只换掉原生那一边（fixture）
//   await rig.open('装备栏')                         // 页签（或 '工坊', '主题' 这样带小分页）
//   rig.mode({ swapConfirm: false })                // Swift 说「进界面模式」
//   await rig.pad('down')                           // 手柄的一下：走桥，和 USB、蓝牙进来的完全一样
//   expect(rig.cuesOf(() => rig.pad('down'))).…     // 这一下发给 Swift 的 PCM 提示
//   expect(pageProblems(rig)).toEqual([])           // 读屏名称、当前状态、残留焦点
//
// 传输层（USB 音频 / 蓝牙发送）在 Swift：一个 padCue 只 emit 一次（PadMode.swift `PadRequests`），所以「不重复反馈」在这一层
// 就是「一下只发一次同一个提示」。布局只替换 jsdom 没有的那部分（`layoutApp`）。
import { act, fireEvent, render } from '@testing-library/react'
import { App } from '../App'
import { fixture } from './setup'
import { workshopFixture } from '../workshop/testing'
import { previewHaptics } from '../haptics/preview'
import type { LightStateDefault } from '../contracts/lights'
import type { MemoNote, MemoSummary } from '../contracts'
import { focusableSelector, isDisabled, tabBarOf } from '../pad/controls'
import { canStop } from '../pad/engine'
import { layoutApp } from '../pad/testLayout'
import type { BridgeClient } from '../bridge'
import type { PadCue, PadKey } from '../pad/protocol'

type Sent = { type: string; payload: Record<string, unknown> }
export interface Native { client: BridgeClient; messages: Sent[]; initial?: () => void }

/** Two light states: a breathing 「正常」 and a blinking, timed 「提醒」. */
export const stageLights: LightStateDefault[] = [
  { name: 'reminder', label: '提醒中', timed: true, look: { color: '#ff7300', effect: 'blink', period: 1, min: 0, max: 1, curve: 1, duty: 0.5, duration: 2, player: 'inherit' } },
  { name: 'normal', label: '正常', timed: false, look: { color: '#004dff', effect: 'breathe', period: 4, min: 0.2, max: 1, curve: 1.4, duty: 0.5, player: '00100' } },
]

/**
 * The native side for the STAGE pages: the workshop fixture (reminders, voice tool, microphone granted) plus two notes for
 * 随手记 (`listMemos`, `readMemo`, `memoShape`), the cue library and the light states 工坊's tools open (ST-12). Only the native boundary is substituted; every page, block and the bridge run as they are.
 */
export function stageFixture() {
  const native = workshopFixture()
  native.snapshot.memo = { folder: '/notes', tags: ['健康'], recording: null, pending: [], repositories: [{ id: 'one', kind: 'github', host: 'github.com', path: 'a/b', label: '甲仓库' }] }
  native.envelope.catalog.settings!.push({ path: 'light.states', label: '状态', kind: 'boolean', defaults: stageLights } as never)
  const haptics = (type: string) => (payload: Record<string, unknown>) => previewHaptics(type, payload)
  const summary = (name: string): MemoSummary => ({ name: `${name}.md`, title: name, time: '09:30', seconds: 12, tags: ['健康'], text: `${name}的正文`, modified: 1, id: name })
  const note = (name: string): MemoNote => ({ title: name.replace('.md', ''), seconds: 12, tags: ['健康'], text: '正文', audio: true, modified: 1 })
  const answers: Record<string, (payload: Record<string, unknown>) => unknown> = {
    listMemos: () => ({ memos: [summary('喝水'), summary('站起来')], tags: ['健康'] }),
    readMemo: payload => note(String(payload.name)),
    memoShape: () => ({ peaks: [0.2, 0.8, 0.4] }),
    getInstalledApplications: () => ({ applications: [], active: null }),
    configStatus: () => ({ warnings: [], lastExternalChange: null, historyError: null }),
    hapticCatalog: haptics('hapticCatalog'), hapticRender: haptics('hapticRender'), hapticPreview: payload => ({ ...haptics('hapticRender')(payload) as object, played: true }),
    setFilter: payload => { native.snapshot.filter = payload.chain as never; return { chain: payload.chain } },
    refreshConnection: () => ({ connection: { outcome: native.snapshot.connection.state === 'connected' ? 'connected' : 'notDetected', hidCount: 0, error: null },
      configuration: { outcome: 'retained', error: null, revision: native.envelope.revision }, finishedAt: '2026-12-20T00:00:00Z', cleanupPending: false }),
  }
  const receive = native.client.receive.bind(native.client)
  native.client.receive = (message: unknown) => {
    const value = message as { id?: string; ok?: boolean; result?: unknown }
    const asked = value?.id ? native.messages.find(sent => sent.id === value.id) : undefined
    const answer = asked && answers[asked.type]
    receive(answer && value.ok ? { ...value, result: answer(asked.payload) } : message)
  }
  return { ...native, answers }
}

/** One frame and the microtasks after it (the engine lands the focus a frame after a page turn). */
export const frame = () => act(async () => { await new Promise(resolve => requestAnimationFrame(() => resolve(null))); for (let i = 0; i < 5; i++) await Promise.resolve() })

/** Marks the engine set, not pictures of them (工坊 › 主题's sample draws a focused row inside an inert, hidden scene). */
const marks = (selector: string) => [...document.querySelectorAll<HTMLElement>(selector)].filter(element => !element.closest('[inert], [aria-hidden="true"]'))

/** Where the engine stands: its focus mark (a disabled control holds it without the browser's focus), else the focus. */
export function standing(): HTMLElement | null {
  const marked = marks('[data-pad-focus]')[0]
  const active = document.activeElement
  return marked ?? (active instanceof HTMLElement && active !== document.body ? active : null)
}

/** The name a screen reader says, worked out the simple way (aria-labelledby, aria-label, label, text with images' labels, title). */
export function accessibleName(element: Element): string {
  const ids = element.getAttribute('aria-labelledby')
  if (ids) return ids.split(/\s+/).map(id => document.getElementById(id)?.textContent?.trim() ?? '').join(' ').trim()
  const label = element.getAttribute('aria-label')
  if (label?.trim()) return label.trim()
  const labels = (element as HTMLInputElement).labels
  if (labels?.length) return [...labels].map(own => own.textContent?.trim() ?? '').join(' ').trim()
  const text = textOf(element).replace(/\s+/g, ' ').trim()
  if (text) return text
  return element.getAttribute('title')?.trim() || (element as HTMLInputElement).placeholder?.trim() || ''
}
function textOf(node: Node): string {
  if (node.nodeType === Node.TEXT_NODE) return node.textContent ?? ''
  if (!(node instanceof Element) || node.getAttribute('aria-hidden') === 'true') return ''
  const own = node.getAttribute('aria-label')
  if (own && node !== node.ownerDocument.activeElement && node.getAttribute('role') === 'img') return ` ${own} `
  return [...node.childNodes].map(textOf).join('')
}

const describe = (element: Element) => `<${element.tagName.toLowerCase()}${element.getAttribute('role') ? ` role=${element.getAttribute('role')}` : ''} ${accessibleName(element).slice(0, 24) || element.className.toString().slice(0, 24)}>`

/** The stops of the shown page (or section), the same set the walk test expects to reach. */
export function pageStops(): HTMLElement[] {
  const page = document.querySelector<HTMLElement>('[data-pad-page]')
  if (!page) return []
  const panel = page.querySelector<HTMLElement>('[data-pad-section]:not([hidden])') ?? page
  return [...panel.querySelectorAll<HTMLElement>(focusableSelector)].filter(element => canStop(element) && !tabBarOf(element) && !element.closest('dialog, [role="dialog"]'))
}

/** 读屏名称：每一站都要有名字（V3：方向词不能从名字里删，所以这里只查「有」，不改名字）。 */
export function unnamed(stops = pageStops()): string[] {
  return stops.filter(element => !accessibleName(element)).map(describe)
}

/** 当前状态：每条翻页条恰好一个 aria-selected；aria-pressed / aria-checked / aria-expanded 只用合法值；aria-current 一块清单里最多一个。 */
export function stateProblems(root: ParentNode = document): string[] {
  const problems: string[] = []
  for (const list of root.querySelectorAll<HTMLElement>('[role="tablist"]')) {
    const selected = list.querySelectorAll('[role="tab"][aria-selected="true"]').length
    // BELL-EXIT: the notice center the bell opens is a page outside the tabs; the bell says so (aria-pressed), no tab is selected.
    const opened = list.closest('[data-pad-tabs]') && document.querySelector('[data-pad-closes][aria-pressed="true"]')
    if (list.querySelector('[role="tab"]') && selected !== (opened ? 0 : 1)) problems.push(`${describe(list)}: ${selected} selected tabs`)
  }
  for (const [attribute, allowed] of [['aria-pressed', ['true', 'false', 'mixed']], ['aria-checked', ['true', 'false', 'mixed']], ['aria-expanded', ['true', 'false']], ['aria-selected', ['true', 'false']]] as const)
    for (const element of root.querySelectorAll(`[${attribute}]`))
      if (!(allowed as readonly string[]).includes(element.getAttribute(attribute)!)) problems.push(`${describe(element)}: ${attribute}="${element.getAttribute(attribute)}"`)
  for (const list of root.querySelectorAll<HTMLElement>('[data-pad-list]')) {
    const current = [...list.querySelectorAll('[aria-current="true"]')].filter(element => element.closest('[data-pad-list]') === list)
    if (current.length > 1) problems.push(`${describe(list)}: ${current.length} rows aria-current`)
  }
  return problems
}

/** 焦点离开不残留：最多一个焦点标记，而且就在现在站的地方；没有拿起的箭头、没有「正在改」留在别处。 */
export function leftovers(): string[] {
  const here = standing()
  const problems: string[] = []
  for (const element of marks('[data-pad-focus]')) if (element !== here) problems.push(`focus mark left on ${describe(element)}`)
  for (const element of marks('[data-pad-held]')) if (element !== here) problems.push(`held mark left on ${describe(element)}`)
  for (const element of marks('[data-pad-active="true"]')) if (!element.contains(here)) problems.push(`editor still active: ${describe(element)}`)
  if (document.querySelector('[data-pad-held-arrows]') && !here?.hasAttribute('data-pad-held')) problems.push('held arrows left on screen')
  return problems
}

/** The keycaps the footer draws now (`data-key` of each hint's icon). */
export const footerKeys = () => [...document.querySelectorAll<HTMLElement>('.b-footer-right [data-key]')].map(cap => cap.dataset.key!)
/** The keycaps on the page tab bar's two ends. */
export const tabBarKeys = () => [...document.querySelectorAll<HTMLElement>('.pad-keycap [data-key]')].map(cap => cap.dataset.key!)

export interface PadRig extends Native {
  /** Swift enters (or leaves) the interface mode; `swapConfirm` is the player's ✕ / ○ swap. */
  mode(options?: { active?: boolean; swapConfirm?: boolean }): void
  /** One controller press, through the bridge as Swift sends it (USB and Bluetooth alike), then a frame. */
  pad(key: PadKey, repeat?: boolean): Promise<void>
  /** The right stick scrolling. */
  scroll(dx: number, dy: number): Promise<void>
  /** One keyboard key on what has the focus, then a frame. */
  key(key: string): Promise<void>
  /** Every `padCue` sent to Swift during `run`. */
  cuesOf(run: () => Promise<void> | void): Promise<PadCue[]>
  /** One controller press and the cues it sent: `now` in its own task (the engine's, and what React rendered for it),
   *  `later` after that (a toggle event, the next frame). */
  press(key: PadKey): Promise<PressCues>
  /** Every `padFocus` kind sent to Swift so far. */
  focusKinds(): string[]
  /** Opens a page tab by its name (the dictionary's), then a section of it by name. */
  open(page: string, section?: string): Promise<void>
}

/** Renders the whole App on a native fixture (default: `fixture()`), lays it out and answers the first reads. */
export async function mountApp(native: Native = fixture()): Promise<PadRig> {
  render(<App client={native.client} />)
  await act(async () => { native.initial?.(); for (let i = 0; i < 5; i++) await Promise.resolve() })
  // Laying out reads the whole page (a third of a walk's time): again only when what it reads has changed.
  let stale = true
  const watch = new MutationObserver(() => { stale = true })
  watch.observe(document.body, { subtree: true, childList: true, attributeFilter: ['role', 'tabindex', 'href', 'data-expanded', 'data-pad-group', 'data-pad-page', 'data-pad-tabs'] })
  const lay = () => { if (watch.takeRecords().length) stale = true; if (stale) { stale = false; layoutApp(document.body) } }
  lay()
  const receive = (type: string, payload: object) => act(() => { native.client.receive({ version: 1, type, payload }) })
  const rig: PadRig = {
    ...native,
    mode: ({ active = true, swapConfirm = false } = {}) => { receive('padMode', { active, surface: 'window', swapConfirm }); lay() },
    pad: async (key, repeat = false) => { lay(); receive('pad', { key, repeat }); await frame(); lay() },
    scroll: async (dx, dy) => { receive('padScroll', { dx, dy }); await frame() },
    key: async key => { lay(); act(() => { fireEvent.keyDown((document.activeElement as HTMLElement | null) ?? document.body, { key }) }); await frame(); lay() },
    cuesOf: async run => {
      const from = native.messages.length
      await run()
      await frame()
      return native.messages.slice(from).filter(message => message.type === 'padCue').map(message => message.payload.cue as PadCue)
    },
    press: async key => {
      lay()
      const cues = (from: number, to?: number) => native.messages.slice(from, to).filter(message => message.type === 'padCue').map(message => message.payload.cue as PadCue)
      const start = native.messages.length
      receive('pad', { key, repeat: false })   // act: the engine, then React's render and effects for it — one task
      const middle = native.messages.length
      await frame(); lay()
      return { now: cues(start, middle), later: cues(middle) }
    },
    focusKinds: () => native.messages.filter(message => message.type === 'padFocus').map(message => String(message.payload.kind)),
    open: async (page, section) => {
      const tab = [...document.querySelectorAll<HTMLElement>('[data-pad-tabs] [role="tab"]')].find(element => element.textContent?.trim() === page)
      if (!tab) throw new Error(`no page tab ${page}`)
      act(() => { tab.focus(); tab.click() }); await frame(); lay()
      if (!section) return
      const inner = [...document.querySelectorAll<HTMLElement>('[data-pad-page] [data-pad-sections] [role="tab"], [data-pad-page] [role="tablist"] [role="tab"]')].find(element => element.textContent?.trim() === section)
      if (!inner) throw new Error(`no section ${section} on ${page}`)
      act(() => { inner.focus(); inner.click() }); await frame(); lay()
    },
  }
  return rig
}

/** Duplicate feedback: the same cue twice for one press. */
export const doubled = (cues: PadCue[]) => cues.filter((cue, index) => cues.indexOf(cue) !== index)

export interface PressCues { now: PadCue[]; later: PadCue[] }
/** The engine's own cues: a block's cue for the same press replaces them. */
const generic = new Set<PadCue>(['select', 'activate', 'close', 'open'])
/**
 * 一下一个提示（input-spec §4）。两种传输都只放最后一个，前一个被切掉多少看传输：
 * - 一下至少一个提示（或者什么都没变时的 wall / deny，也是一个）；
 * - 同一个任务里（`now`）不重复；最多是引擎的通用提示后面跟一个积木自己的（它在声音出去以前就替换了前一个）；
 * - 已经有提示时，之后（toggle、下一帧）不再来一个。
 */
export function cueProblems({ now, later }: PressCues): string | null {
  const all = [...now, ...later]
  if (!all.length) return 'no cue'
  if (doubled(now).length) return `the same cue twice: ${now.join(', ')}`
  if (now.length > 2 || (now.length === 2 && !generic.has(now[0]))) return `${now.length} cues in one go: ${now.join(', ')}`
  if (now.length && later.length) return `a cue after the press had one: ${now.join(', ')} then ${later.join(', ')}`
  if (later.length > 1) return `${later.length} cues after the press: ${later.join(', ')}`
  return null
}

export interface WalkStep { at: string; cues: PressCues }
/**
 * 从这一页的页签往下走（手柄 ↓），每一下记下停在哪、发了哪些提示，直到走不动。返回走过的站和每一下的提示。
 * The first press of a session only shows the focus ring (spec 5.8): the walk starts after it.
 */
export async function walkDown(rig: PadRig, limit = 80): Promise<{ seen: HTMLElement[]; steps: WalkStep[] }> {
  const tab = document.querySelector<HTMLElement>('[data-pad-tabs] [role="tab"][aria-selected="true"]')!
  act(() => tab.focus())
  await rig.pad('down')
  const seen: HTMLElement[] = [], steps: WalkStep[] = []
  for (let i = 0, idle = 0; i < limit && idle < 2; i++) {
    const cues = await rig.press('down')
    const here = standing()
    steps.push({ at: here ? describe(here) : '(nothing)', cues })
    if (here && !seen.includes(here)) { seen.push(here); idle = 0 } else idle++
  }
  return { seen, steps }
}

/**
 * 返回路径：从现在站的地方一直按 ○，每一下只退一层，几下之内回到顶上的页签；路上不碰壁，每一下恰好一个提示。
 * Returns the stations on the way and any problem.
 */
export async function backHome(rig: PadRig, limit = 8): Promise<{ path: string[]; problems: string[] }> {
  const path: string[] = [], problems: string[] = []
  const home = () => document.querySelector<HTMLElement>('[data-pad-tabs] [role="tab"][aria-selected="true"]')
  for (let i = 0; i < limit; i++) {
    if (standing() === home()) return { path, problems }
    const cues = await rig.press('back')
    const here = standing()
    path.push(here ? describe(here) : '(nothing)')
    if ([...cues.now, ...cues.later].includes('wall')) problems.push(`○ hit the wall at ${path.at(-1)}`)
    const wrong = cueProblems(cues)
    if (wrong) problems.push(`○ at ${path.at(-1)}: ${wrong}`)
  }
  if (standing() !== home()) problems.push(`○ ×${limit} did not reach the page tab (stuck at ${path.at(-1)})`)
  return { path, problems }
}

/** The stops of the page the walk did not reach (same rule as rules/walk.test.tsx). */
export const unreached = (seen: HTMLElement[]) => pageStops().filter(element => !isDisabled(element) && !element.parentElement?.closest('[data-pad-group]') && !seen.includes(element)).map(describe)

const layers = 'dialog[open], [role="dialog"][aria-modal="true"]'
/** Waits until no modal layer is open (a drawer slides out on a timer before it is gone, TASTE-520). */
export async function settleLayers(limit = 50) {
  for (let i = 0; i < limit && document.querySelector(layers); i++) await act(async () => { await new Promise(resolve => setTimeout(resolve, 20)) })
  await frame()
}

/**
 * 进去再回来（V3：进入抽屉、退出编辑器、恢复焦点）：焦点放在 `pick` 选中的那一站上按 ✕，再按 ○ 直到回到它。
 * ✕ 和之后每一下 ○ 都恰好一个提示；最后焦点回到打开它的那个控件，没有残留。
 */
export async function enterAndBack(rig: PadRig, pick: (name: string) => boolean, limit = 4): Promise<{ entered: string; problems: string[] }> {
  const target = pageStops().find(element => pick(accessibleName(element)))
  if (!target) return { entered: '', problems: ['no such stop on the page'] }
  act(() => target.focus())
  const problems: string[] = []
  const wrong = cueProblems(await rig.press('confirm'))
  if (wrong) problems.push(`✕ on ${describe(target)}: ${wrong}`)
  const entered = standing() ? describe(standing()!) : '(nothing)'
  for (let i = 0; i < limit && standing() !== target; i++) {
    const back = cueProblems(await rig.press('back'))
    await settleLayers()
    if (back) problems.push(`○ from ${entered}: ${back}`)
  }
  if (standing() !== target) problems.push(`○ did not come back to ${describe(target)} (at ${standing() ? describe(standing()!) : 'nothing'})`)
  problems.push(...leftovers())
  return { entered, problems }
}

/** 键帽切换：手柄画 PlayStation 键（交换确认后 ✕ ○ 对调），键盘画键盘键；底栏和翻页条两头都跟着换。Leaves the controller on, unswapped. */
export async function keycapProblems(rig: PadRig, backOnly = false): Promise<string[]> {
  const problems: string[] = []
  rig.mode({ swapConfirm: false }); await rig.pad('up'); await rig.pad('down')
  const target = standing()
  if (backOnly && (!target || !isDisabled(target))) problems.push('expected a disabled stop')
  const pad = footerKeys()
  if (pad.includes('cross') === backOnly || !pad.includes('circle')) problems.push(`controller footer: ${pad.join(' ')}`)
  if (!tabBarKeys().includes('l1') || !tabBarKeys().includes('r1')) problems.push(`controller tab bar: ${tabBarKeys().join(' ')}`)
  rig.mode({ swapConfirm: true }); await rig.pad('up'); await rig.pad('down')
  const swapped = footerKeys()
  const expected = pad.map(key => key === 'cross' ? 'circle' : key === 'circle' ? 'cross' : key)
  if (swapped.join(' ') !== expected.join(' ')) problems.push(`swapped footer: ${swapped.join(' ')} (expected ${expected.join(' ')})`)
  await rig.key('ArrowUp'); await rig.key('ArrowDown')
  const board = footerKeys()
  if (board.includes('enter') === backOnly || !board.includes('esc') || board.some(key => key === 'cross' || key === 'circle')) problems.push(`keyboard footer: ${board.join(' ')}`)
  if (!tabBarKeys().includes('q') || !tabBarKeys().includes('e')) problems.push(`keyboard tab bar: ${tabBarKeys().join(' ')}`)
  rig.mode()
  return problems
}

/** 兼容键：键盘 Q / E 翻页、[ / ] 翻小分页（有的话），翻过去再翻回来回到同一页；手柄 L1 / R1、L2 / R2 也一样，每一下一个提示。 */
export async function compatKeyProblems(rig: PadRig): Promise<string[]> {
  const problems: string[] = []
  const page = () => document.querySelector('[data-pad-tabs] [role="tab"][aria-selected="true"]')?.textContent?.trim()
  const section = () => document.querySelector('[data-pad-page] [data-pad-sections] [role="tab"][aria-selected="true"]')?.textContent?.trim()
  const start = { page: page(), section: section() }
  for (const [forward, back, read, what] of [['e', 'q', page, 'page'], [']', '[', section, 'section']] as const) {
    if (!read()) continue
    await rig.key(forward)
    // 组合键翻到宏时焦点落在搜索框，直接按 [ 会输入文字。先退回小分页条。
    if (document.activeElement?.matches('input[data-field="text"]')) await rig.key('Escape')
    await rig.key(back)
    if (read() !== start[what]) problems.push(`keyboard ${forward} ${back}: ${what} is ${read()}, not ${start[what]}`)
  }
  for (const [forward, back, read, what] of [['nextTab', 'prevTab', page, 'page'], ['nextSection', 'prevSection', section, 'section']] as const) {
    if (!read()) continue
    // 空中作画独占 R2。验证它安静地留在当前页，再用 L2 绕到末页、R2 返回。
    if (what === 'section' && document.querySelector('[data-pad-triggers-taken~="r2"] [data-pad-sections] [aria-selected="true"]')) {
      const taken = await rig.cuesOf(() => rig.pad(forward))
      if (taken.length || read() !== start.section) problems.push('reserved R2 changed section or emitted a cue')
      const reverse = await rig.cuesOf(async () => { await rig.pad(back); await rig.pad(forward) })
      if (reverse.length !== 2 || read() !== start.section) problems.push('L2 / R2 round trip failed')
      continue
    }
    const cues = await rig.cuesOf(async () => { await rig.pad(forward); await rig.pad(back) })
    if (read() !== start[what]) problems.push(`controller ${forward} ${back}: ${what} is ${read()}, not ${start[what]}`)
    if (cues.length !== 2) problems.push(`controller ${forward} ${back}: ${cues.length} cues (${cues.join(', ')})`)
  }
  return problems
}
