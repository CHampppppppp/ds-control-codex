// 焦点引擎（规范第 5 节）。焦点就是浏览器自己的焦点；键盘模拟和手柄事件都进 `handle`。
// 引擎只认 DOM：页面用 data-pad-* 属性告诉它哪里是一站、哪里是列表、哪个按钮是主操作，不用改写现有控件。
//
//   data-pad-tabs       顶上六个页签那一排（3.1）
//   data-pad-page="名"  这一页的内容；每页记住焦点（5.4）
//   data-pad-group      对外算一站，✕ 进去、○ 出来（3.3、5.3）；里面 data-pad-current 是进去时落的位置
//   data-pad-adjust     选项行（TASTE-204）：← → 发 `padadjust` 事件（detail: { step: -1 | 1, repeat }），行改了值就 preventDefault，
//                       没改（到头）就碰壁；属性的值是 ✕ 做什么（toggle / next / type），写在提示条上
//   data-pad-open       刚出现就在编辑中的输入框（选项行里打一个准确的数）：✕ / 回车确认，○ / Esc 放弃
//   data-pad-segments   分段选择，← → 在段之间走；到头再按，走到旁边的东西（同一行的，或旁边那一栏的），旁边没有就碰壁（3.6）；按住连发时到头停住
//   data-pad-sections   这一页的小分页条：和顶上页签同一种翻页条，L2 / R2 翻；○ 从内容先回到它
//   data-pad-open="edit"  刚出现就在编辑中、而且手柄进来的就交给平常映射的输入框（M2：标签行「新标签」开的小输入，能听写）
//   data-pad-r2         一张列表的题头（Select 的 `pull`）：✕ 或 R2 按到底都展开它；焦点在它上面时 R2 有抽屉阻力（`padTrigger`）
//   data-field          积木里的输入框（text / multiline / integer / decimal）：✕ 进入编辑，✕ 确认，○ 放弃
//   data-pad-primary    △ 按它（4.2），停用时播「拒绝」；="unwalked"：它在一块不进走法的板上（data-pad-skip，PF-01 方案板），△ 照样按得到
//   data-pad-cue        △ 按它时播哪个提示（默认 activate；PF-01 的导出是 detent）
//   data-pad-hints      自画编辑器以外的控件也可以写自己的提示条（PF-01 方案行：↑↓ 换一个方案 · ✕ 改键位）
//   data-pad-back       整页（校准、教程）里 ○ 按它
//   data-pad-closes     顶栏上打开一页的开关（铃铛 → 提醒中心）：aria-pressed="true" 时 ○ 按它关上，焦点回到它（BELL-EXIT）
//   data-pad-options    Options 在这一行上发 `padoptions` 事件，行自己打开菜单（4.2）
//   data-pad-layer      页面里开着的浮层（Popover）：方向键只在它里面走，○ 收起它才回到页面（UI-0.6.1）
//   data-pad-list / data-pad-detail  左清单右详情：在详情里按 ○ 回到清单里 aria-current 的那一行（blocks-followups）
//   data-pad-step / min / max   数字框、滑块每格多少、范围（3.8、3.9）
//   data-pad-scroll     焦点不在任何能滚的一块里时，右摇杆滚它（AIDA 的对话，焦点平时在输入框上）
//   data-pad-reason     停用时提示条上写的原因
//   data-pad-skip       不让焦点停（样稿横幅等）
//   data-pad-escape     页面里展开的选择面板：○ 发 Esc 给它，让它自己收起（5.7 第一步）
//   data-pad-toggle-cue 一个 <details> 开合时自己播提示（Popover 的 drawer-in / drawer-out）：✕ / ○ 让它开合时引擎不再播 activate / close（ST-15 一下一个提示）
//   data-pad-keyboard="native"  这一块自己处理键盘（按键录制），键盘模拟不拦
//   data-pad-widget     自己画的编辑器（音圈包络）：焦点在它上面时方向、✕、○、△、Options 先发 `padkey` 事件给它
//                       （detail: { key, repeat }），它 preventDefault 就算用掉；data-pad-hints 写提示条，
//                       data-pad-active 时焦点框换强调色（正在改）
//   data-pad-hold="lr:说明,confirm:说明,…"  ✕ 拿起来以后手柄交给它（扳机工作台的曲线）：方向键 → Arrow 按键，✕ → Enter，
//                       ○ → Escape，△ → +，Options → Delete，右摇杆 → `padscroll` 事件（detail: dx, dy）；它不要的 ✕ / ○
//                       （没有 preventDefault）就是放下。提示条按这个属性写（它自己随状态改）
//   data-pad-triggers="value" 拿起来的取色器：L2 / R2 变成 PageDown / PageUp 交给它（明暗），不翻小分页（TASTE-213）
//   data-pad-triggers="feel"  这一块里拿起来的曲线（data-pad-hold）在时 L2 / R2 只给扳机效果，不翻小分页；放下就照常翻
//   data-pad-triggers-taken="r2"  小分页条外面的一层写着这一页自己占着哪个扳机（"l2"、"r2"、"l2 r2"）：手柄按这个扳机不翻小分页，
//                       也不出声（实验室的空中作画按住 R2 画，B7）；键盘的 [ ] 照常翻
import { around, closestTo, meets, nearest, panAt, passes, upTo, wallPan, type Box, type Candidate as At } from './geometry'
import { focusKindOf, focusableSelector, hintsFor, isDisabled, isField, isNumberField, isTextField, kindOf, mainTabs, pageKeys, tabBarOf, widgetHints, type ControlKind, type Hint } from './controls'
import type { PadCue, PadDirection, PadFocusKind, PadInput } from './protocol'
import { t } from '../i18n'

/** Pixels of scrolling per ratchet click (the same as `ScrollRatchet.pitch` in Sources/DSRuntime/WebHaptics.swift). */
export const scrollPitch = 120
/** The closest two scroll clicks come, in ms (at most 20 a second; `ScrollRatchet.gap`). */
export const scrollGap = 50
/** Two scrolls further apart than this (ms) are two pushes of the stick. */
const pushGap = 200
export type PadSource = 'pad' | 'keyboard'
export interface PadHost {
  cue(cue: PadCue, pan: number): void
  focusKind(kind: PadFocusKind): void
  /** △：撤销提示在时撤销（返回 'undo'），否则交给引擎找 data-pad-primary。 */
  undo(): boolean
  /** TASTE-207: apply the footer's draft when △ has nothing else to press; false when there is none. */
  draft?(): boolean
  /** 焦点框、提示条要重画。 */
  changed(): void
}

export interface PadView { target: HTMLElement | null; kind: ControlKind; hints: Hint[]; visible: boolean; reason: string | null
  /** 数字框、滑块拿起来了（正在改）：焦点框换成强调色。 */
  held?: boolean
  /** 在练习区里（手柄是平常的映射）：提示条上一直写着怎么出来。 */
  practice?: string | null }

/** The cue for closing a layer: its own when it has an exit motion (`data-pad-close-cue`, the edit drawer), else `close`. */
const closeCue = (layer: Element): PadCue => (layer.getAttribute('data-pad-close-cue') as PadCue | null) ?? 'close'
/** What finds a control again after the page drew it anew: its setting, its role and its name (not its value). */
const identityOf = (element: HTMLElement) => [element.closest('[data-setting]')?.getAttribute('data-setting') ?? '', element.getAttribute('role') ?? element.tagName, element.getAttribute('aria-label') ?? element.textContent ?? ''].join('\n')
/** Where a control stood, for when the page takes it away. `around`: what it was in, from the inside out. */
interface Stand { element: HTMLElement; identity: string; page: string | null; box: Box; around: Element[] }
type Candidate = At<HTMLElement>
const directions = new Set<PadInput>(['up', 'down', 'left', 'right'])
const reducedMotion = () => typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches

export function boxOf(element: Element): Box {
  const rect = element.getBoundingClientRect()
  return { left: rect.left, top: rect.top, width: rect.width, height: rect.height }
}

/** 看得见、能停（停用的也能停，为了读到原因）。 */
export function canStop(element: HTMLElement): boolean {
  return mayStop(element) && shown(element)
}

/** `canStop` 里便宜的那几样：不在藏起来的地方、不是别的页签、有大小。 */
function mayStop(element: HTMLElement): boolean {
  if (element.closest('[aria-hidden="true"], [inert], [data-pad-skip], .sr-only, [hidden]')) return false
  // UNIFY：翻页条对外只有一站——当前那一页的页签；← → 在条上换页。
  if (element.getAttribute('role') === 'tab' && tabBarOf(element) && element.getAttribute('aria-selected') !== 'true') return false
  // 收起的 <details> 里面的东西（Chrome 里它们照样有大小），除了它自己的 summary。
  const closed = element.closest('details:not([open])')
  if (closed && element.closest('summary')?.parentElement !== closed) return false
  const box = element.getBoundingClientRect()
  return box.width >= 2 && box.height >= 2
}

/** `canStop` 里贵的那一样：算出来的样式（jsdom 里每次都要过一遍所有样式表）。只对真要停的那一个问（pad-speed）。 */
function shown(element: HTMLElement): boolean {
  const style = getComputedStyle(element)
  return style.visibility !== 'hidden' && style.display !== 'none'
}

export class PadEngine {
  /** 焦点框显示着（用过手柄或方向键以后）。鼠标一动就收起（5.8）。 */
  visible = false
  /** 停在停用控件上：浏览器焦点给不了停用的按钮，引擎自己记着。 */
  parked: HTMLElement | null = null
  /** 正在输入的文字框（3.13）；不是它时文字框只是「框住」。 */
  typing: HTMLElement | null = null
  private memory = new Map<string, HTMLElement>()
  /** TASTE-905: the control the engine itself just focused and asked to scroll into view. While a smooth scroll is still
   *  catching up (a held stick repeats faster than it), that control can be below the window: it is not one the right
   *  stick scrolled away (5.6), so the next press goes on from it instead of jumping back to what is on screen. */
  private revealed: HTMLElement | null = null
  /** TASTE-905: the last control focused in each layer (the page, or an open dialog), not counting menus. When a dialog
   *  closes, focus goes back to the last one in the layer now on top: a delete confirm opened from a row in a drawer
   *  hands back to that row, not to what opened the drawer behind it. */
  private lastIn = new WeakMap<object, Stand>()
  private wallRepeat = false
  private scrolled = 0
  private scrolledAt: number | undefined
  private clickedAt: number | undefined
  private scrollEdge = false
  /** The push of the right stick going on: the block it scrolls. */
  private push: { from: HTMLElement | null; target: HTMLElement; way: number; at: number } | undefined
  private lastKind: PadFocusKind | null = null
  /** 拿起来正在改的数字框 / 滑块，和拿起前的值（○ 还原用）。 */
  held: { input: HTMLInputElement; value: string } | null = null
  /** 进了教程、校准的练习区（4.1）：手柄回到平常的映射，收不到导航事件；焦点离开这块就回到界面模式。 */
  native: HTMLElement | null = null
  /** 拿起来的 `data-pad-hold` 控件：方向键交给它。拿起 / 放下时在它上面发 `padhold`（detail: true / false，冒泡），
   *  页面据此做「只有拿起时才有」的事（扳机工作台：拿起曲线才把效果送到扳机）。 */
  private carried_: HTMLElement | null = null
  get carrying(): HTMLElement | null { return this.carried_ }
  set carrying(next: HTMLElement | null) {
    const before = this.carried_
    if (before === next) return
    this.carried_ = next
    if (before?.isConnected) before.dispatchEvent(new CustomEvent('padhold', { detail: false, bubbles: true }))
    next?.dispatchEvent(new CustomEvent('padhold', { detail: true, bubbles: true }))
  }
  /** Where the last key came from: a box that opens being edited (`data-pad-open="edit"`) is the controller's only after a pad key. */
  private lastSource: PadSource = 'keyboard'
  /** UNIFY：正在编辑的输入框（积木）。`pad`：手柄进来的——原生是 'edit'（平常映射，✕ ○ 仍发给页面）。 */
  editing: { field: HTMLElement; pad: boolean } | null = null

  constructor(private host: PadHost, private doc: Document = document) {}

  /** The engine moving the focus itself (walking): that only points at a control. */
  private moving = false
  private own(move: () => void) { this.moving = true; try { move() } finally { this.moving = false } }
  /** The text box the mouse just went down on. */
  private clicked: HTMLElement | null = null
  /**
   * A text box the mouse clicked into is being typed in, the same as one entered with ✕ (docs/ui-rules.md §输入框):
   * the controller goes back to its ordinary mappings there, so voice input, the stick caret and the macro layer
   * work in every box alike, and ✕ / ○ still confirm / give up.
   */
  private enterTyped(element: HTMLElement) {
    if (this.native === element || this.editing?.field === element || isDisabled(element) || kindOf(element) === 'widget') return false
    if (isField(element)) { this.editing = { field: element, pad: true }; this.lastKind = 'edit' }
    else if (isTextField(element) && !element.closest('[data-pad-keyboard="native"]')) this.lastKind = 'native'
    else return false
    this.typing = element; this.native = element
    this.host.focusKind(this.lastKind); this.host.changed()
    return true
  }

  // ---------- 读 DOM ----------

  current(): HTMLElement | null {
    if (this.parked?.isConnected) return this.parked
    const active = this.doc.activeElement
    return active instanceof HTMLElement && active !== this.doc.body && active !== this.doc.documentElement ? active : null
  }
  /** 焦点锁在最上面一层：手柄下拉列表 > Radix 菜单 > 弹窗 > 整页。 */
  scope(): ParentNode {
    const menu = this.doc.querySelector<HTMLElement>('[data-pad-menu]')
    if (menu) return menu
    const radix = [...this.doc.querySelectorAll<HTMLElement>('[role="menu"]')].filter(canStop).at(-1)
    if (radix) return radix
    return this.topDialog() ?? this.doc
  }
  /** 最上面的弹窗：`<dialog>`，或者自己画的 `role="dialog" aria-modal="true"`（选应用、选 Mac 按键）。 */
  topDialog(): HTMLElement | null {
    const open = [...this.doc.querySelectorAll<HTMLElement>('dialog[open], [role="dialog"][aria-modal="true"]')].filter(element => element.tagName === 'DIALOG' || canStop(element))
    // 页面里的抽屉在 DOM 里可能排在后面打开的确认框之后：焦点在哪一层，哪一层就在最上面（最深的那个）。
    const focused = this.doc.activeElement
    return open.filter(element => focused && element.contains(focused)).at(-1) ?? open.at(-1) ?? null
  }
  private groupOf(element: Element | null, scope: ParentNode): HTMLElement | null {
    const group = element?.parentElement?.closest<HTMLElement>('[data-pad-group]') ?? null
    return group && (scope === this.doc || (scope as Element).contains(group)) ? group : null
  }
  /** Where the directions walk from `from`: an open popover it stands in (○ closes it), else the whole layer. */
  private areaOf(from: HTMLElement | null, scope: ParentNode): ParentNode {
    const layer = from?.closest<HTMLElement>('[data-pad-layer]')
    return layer && (scope === this.doc || (scope as Element).contains(layer)) ? layer : scope
  }
  /** 和 `from` 在同一层的控件（同一个分组里，或都不在分组里）。 */
  stops(from: HTMLElement | null): HTMLElement[] {
    return this.maybeStops(from).filter(shown)
  }
  /** `stops` 还没问样式的那一步：拿到以后只对挑中的那个问 `shown`，结果和 `stops` 一样，省下每个控件都算一遍样式（pad-speed）。 */
  private maybeStops(from: HTMLElement | null): HTMLElement[] {
    const scope = this.scope()
    const level = from && (scope === this.doc || (scope as Element).contains(from)) ? this.groupOf(from, scope) : null
    const all = [...this.areaOf(from, scope).querySelectorAll<HTMLElement>(focusableSelector)]
    if (scope instanceof HTMLElement && scope.matches(focusableSelector)) all.unshift(scope)
    return all.filter(element => element !== scope && mayStop(element) && this.groupOf(element, scope) === level)
  }
  private inScope(element: HTMLElement | null): element is HTMLElement {
    const scope = this.scope()
    return !!element && (scope === this.doc || (scope as Element).contains(element))
  }
  private pan(element: Element | null) { return element ? panAt(boxOf(element), this.doc.documentElement.clientWidth || window.innerWidth) : 0 }
  pageName(): string | null { return this.doc.querySelector<HTMLElement>('[data-pad-page]')?.dataset.padPage ?? null }
  private pageRoot(): HTMLElement | null { return this.doc.querySelector<HTMLElement>('[data-pad-page]') }
  private tabs(): HTMLElement[] { const list = mainTabs(this.doc); return list ? [...list.querySelectorAll<HTMLElement>('[role="tab"]')] : [] }
  /** BELL-EXIT：按下的顶栏开关（`data-pad-closes`，aria-pressed="true"）：它打开的那一页正开着。 */
  private opener(): HTMLElement | null { return [...this.doc.querySelectorAll<HTMLElement>('[data-pad-closes][aria-pressed="true"]')].find(element => !isDisabled(element)) ?? null }
  private selectedTab(): HTMLElement | null { return this.tabs().find(tab => tab.getAttribute('aria-selected') === 'true') ?? null }
  /** 这一页的小分页条上当前那一页的页签（没有小分页就是 null）。 */
  private sectionTab(): HTMLElement | null { return this.sectionTabs().find(tab => tab.getAttribute('aria-selected') === 'true' && canStop(tab)) ?? null }
  /** 第二版：这一页的小分页条（`data-pad-sections`），L2 / R2 翻。 */
  private sectionTabs(): HTMLElement[] { return [...this.doc.querySelectorAll<HTMLElement>('[data-pad-page] [data-pad-sections] [role="tab"]')] }
  /** 记位置用的键：页名，有小分页时再加小分页名（每个小分页各记各的）。 */
  private placeOf(element: Element | null): string | null {
    const page = element?.closest<HTMLElement>('[data-pad-page]')?.dataset.padPage
    if (!page || tabBarOf(element!)) return null   // 翻页条不算这一页里「上次停的位置」
    const section = element!.closest<HTMLElement>('[data-pad-section]')?.dataset.padSection
    return section ? `${page}/${section}` : page
  }

  view(): PadView {
    const target = this.current()
    const kind = kindOf(target)
    const disabled = !!target && isDisabled(target)
    const scope = this.scope()
    const inGroup = !!target && !!this.groupOf(target, scope) && !target.hasAttribute('data-pad-group')
    const row = target?.closest<HTMLElement>('[data-pad-row]')
    const head = !!row && target!.hasAttribute('data-pad-row-head')
    const carried = !!target && this.carrying === target
    const own = !carried && (kind === 'widget' || !!target?.dataset.padHints) && !disabled ? widgetHints(target!) : null
    const hints: Hint[] = this.native && this.editing?.field !== target ? [] : carried ? holdHints(target!) : own ?? hintsFor(kind, { typing: !!target && this.typing === target, editing: !!target && this.editing?.field === target, inGroup, disabled, back: head && row!.dataset.expanded === 'true' ? t('pad.hint.collapse.action') : this.backLabel(target), held: !!target && this.held?.input === target, row: head && row!.dataset.expanded !== 'true' ? 'closed' : undefined, adjust: target?.dataset.padAdjust })
    const extra: Hint[] = []
    // A control may name what Options does on it: data-pad-options="切开或试听".
    if (target?.closest('[data-pad-options]') && !disabled) extra.push(['options', target.closest<HTMLElement>('[data-pad-options]')!.dataset.padOptions || t('pad.hint.options.action')])
    // TASTE-207: a curve picked up on the trigger bench gives L2 / R2 to the feel; the footer says so (the page has no key list).
    const feel: Hint[] = carried && target!.closest('[data-pad-triggers="feel"]') ? [['triggers', t('trigger.feel.label')]] : []
    // M2: a list's head that R2 opens too says so (✕ 展开 · R2 拉开 · ○ …).
    if (target?.hasAttribute('data-pad-r2') && !disabled && !this.native) hints.splice(0, hints.length, ['confirm', t('pad.hint.expand.action')], ['r2', t('pad.hint.pull.action')], ['back', this.backLabel(target)])
    const active = kind === 'widget' && target!.dataset.padActive === 'true'
    // TB-03: the page's own keys (□ 保存 · △ 用这套) go before ○, while nothing is picked up or typed into.
    const page = carried || this.editing || this.typing || this.native ? [] : pageKeys(target)
    if (page.length) {
      const mine = [...hints, ...extra].slice(0, own ? 5 : 3), back = mine.filter(([glyph]) => glyph === 'back')
      const keys = [...mine.filter(([glyph]) => glyph !== 'back' && !page.some(([key]) => key === glyph)), ...page, ...back].slice(-5)
      return { target, kind, hints: [...keys, ...feel], visible: this.visible, reason: disabled ? target!.dataset.padReason ?? target!.title ?? t('pad.disabled.status') : null, practice: this.practiceNote(), held: active || (!!target && this.held?.input === target) }
    }
    return { target, kind, hints: [...[...hints, ...extra].slice(0, own || carried ? 5 : 3), ...feel], visible: this.visible, reason: disabled ? target!.dataset.padReason ?? target!.title ?? t('pad.disabled.status') : null, practice: this.practiceNote(), held: carried || active || (!!target && this.held?.input === target) }
  }
  // 平常的映射里手柄要长按 Options 才是 Esc（✕ 左键、○ 右键）。这一步本身就在练 Esc 时，Esc 归练习，只能点外面出来。
  private practiceNote(): string | null {
    if (!this.native) return null
    if (this.editing?.field === this.native) return null   // 提示条右边写着 ✕ 确认 ○ 放弃
    if (this.typing === this.native) return t('pad.typing.hint')
    return this.native.hasAttribute('data-pad-keep-escape') ? t('pad.practice.outside.hint') : t('pad.practice.hint')
  }
  private backLabel(target: HTMLElement | null): string {
    if (this.doc.querySelector('[data-pad-menu]') || target?.closest('[data-pad-escape]')) return t('pad.hint.collapse.action')
    const scope = this.scope()
    if (target && this.groupOf(target, scope) && !target.hasAttribute('data-pad-group')) return t('pad.hint.leave.action')
    if (this.topDialog()) return t('action.cancel.action')
    if (this.opener()) return t('action.close.action')
    if (!mainTabs(this.doc) && this.doc.querySelector('[data-pad-back]')) return t('action.back.action')
    return this.sectionTab() && !target?.closest('[data-pad-sections]') && !target?.closest('[data-pad-tabs]') ? t('pad.hint.sections.action') : t('pad.hint.tabs.action')
  }

  // ---------- 动作 ----------

  private say(cue: PadCue, pan = 0) { this.host.cue(cue, pan) }
  private wall(direction: PadDirection | null, repeat: boolean) {
    // 连发撞墙只播一次（7.1 repeat）。
    if (repeat && this.wallRepeat) return
    this.wallRepeat = repeat
    this.say('wall', direction ? wallPan(direction) : 0)
  }

  /** ST-15: the page played a cue of its own while the engine was moving the focus (the control's arrival cue: a step
   *  onto another theme is a `detent`, onto another colour of the sample an `edge`). */
  private arrivalCue = false
  /** ST-15: every cue a page or block plays (`usePadCue`) passes here first. One press, one cue (input-spec §4): on both
   *  transports a later cue cuts off the one playing (USB: the one `feedback` playback; Bluetooth: `stopCoils`), and how
   *  much of the first is felt before the cut depends on the transport's timing, so a doubled cue feels different on each. */
  heard() { this.spoken = true; if (this.moving) this.arrivalCue = true }
  /** ST-15: a page or block played a cue since the engine last pressed something for the player (`press`). */
  private spoken = false
  /** Presses `element` for the player: the page's own cue for it (drawer-in, theme-roll, a dialog's open) replaces the
   *  engine's `cue`; only when the page says nothing does the engine play `cue` (input-spec §4 一下一个提示). */
  private press(element: HTMLElement, cue: PadCue) {
    const pan = this.pan(element), before = this.topDialog()
    this.quiet(() => element.click(), cue, pan, element)
    this.afterAction(before)
  }
  /**
   * Runs `act` for the player and plays `cue` for it, unless the page plays its own for the same thing: a cue a block
   * plays during `act` (a roll's `theme-roll`, a refusal's `deny`), or a popover that `act` opened or shut (its `<details>`
   * carries `data-pad-toggle-cue`: it plays `drawer-in` / `drawer-out` when its toggle event comes, a task later).
   * Decided at once, so the engine's own cue is never later than before.
   */
  private quiet(act: () => void, cue: PadCue, pan: number, at: HTMLElement) {
    const details = at.closest<HTMLDetailsElement>('details[data-pad-toggle-cue]'), was = details?.open
    this.spoken = false
    act()
    if (!this.spoken && !(details && details.open !== was)) this.say(cue, pan)
  }

  /** Moves the focus and plays `select`, unless the control said its own arrival cue on the way in (that one replaces it). */
  private arrive(element: HTMLElement) {
    this.focus(element)
    if (!this.arrivalCue) this.say('select', this.pan(element))
  }

  /** 把焦点放到 `element` 上，滚到看得见（2.4 留白靠 CSS 的 scroll-margin）。 */
  focus(element: HTMLElement) {
    this.arrivalCue = false
    if (this.editing && this.editing.field !== element) this.endEdit('commit')
    this.typing = null
    if (isDisabled(element) && (element as HTMLButtonElement).disabled) {
      this.parked = element
      ;(this.doc.activeElement as HTMLElement | null)?.blur?.()
    } else {
      this.parked = null
      if (element.hasAttribute('data-pad-group') && !element.hasAttribute('tabindex')) element.tabIndex = -1
      this.own(() => element.focus({ preventScroll: true }))
    }
    this.stood(element)   // a window without the keyboard gets no focus event to remember it by
    // 展开的列表里一格一格走（摇杆连发很快）不用平滑滚动：平滑动画跟不上连发，列表会一顿一顿地追焦点。
    const instant = reducedMotion() || !!element.closest('[data-pad-menu]')
    // What is pinned in its scroll area stands still: nothing scrolls for it.
    const area = scrollAreas(this.doc)(element).at(0), pin = area && pinnedIn(element, area)
    if (!area || !pin || !meets(boxOf(pin), boxOf(area))) element.scrollIntoView?.({ block: 'nearest', inline: 'nearest', behavior: instant ? 'auto' : 'smooth' })
    this.revealed = element
    this.reportKind()
    this.host.changed()
  }
  private reportKind() {
    const current = this.current()
    if (this.native && this.native.isConnected && !this.native.closest('[hidden]') && current && this.native.contains(current)) return
    this.native = null
    const kind = focusKindOf(kindOf(current))
    if (kind !== this.lastKind) { this.lastKind = kind; this.host.focusKind(kind) }
  }
  private firstOfPage(): HTMLElement | null {
    const page = this.pageRoot()
    if (!page) return null
    // 这一页内容里的第一个控件（翻页条不算；有小分页时只看当前那一页）。
    const panel = page.querySelector<HTMLElement>('[data-pad-section]:not([hidden])') ?? page
    return this.maybeStops(null).find(element => panel.contains(element) && !tabBarOf(element) && shown(element)) ?? null
  }

  /** 鼠标动了：收起焦点框（5.8）。 */
  /** 鼠标（或手柄平常映射的 ✕ 左键）按在练习区外面：离开练习区。 */
  pressed(target: EventTarget | null) {
    // 点框外面 = 确认（焦点不一定会离开输入框，所以这里说一声）。
    if (this.editing && !(target instanceof Node && this.editing.field.contains(target))) this.endEdit('commit')
    if (this.native && !(target instanceof Node && this.native.contains(target))) this.leaveNative()
    const box = target instanceof HTMLElement ? target.closest<HTMLElement>('input, textarea') : null
    this.clicked = null
    if (box && (isField(box) || isTextField(box))) { if (this.doc.activeElement === box) this.enterTyped(box); else this.clicked = box }
  }
  pointer(target: EventTarget | null) {
    if (this.visible || this.parked) { this.visible = false; this.parked = null; this.host.changed() }
    if (target instanceof HTMLElement && isTextField(target.closest('input, textarea, [contenteditable="true"]'))) this.typing = target.closest('input, textarea, [contenteditable="true"]') as HTMLElement
  }
  /** The control `focused` last heard of. */
  private seen: HTMLElement | null = null
  /** M2: the page moved the focus itself after a key (a list putting it on its chosen item, a box opened in place) and no
   *  focus event came: a page whose window is not the key window gets none (the memo panel behind another app). */
  private catchUp() {
    const now = this.current()
    if (now && now !== this.seen && now !== this.doc.body) this.focused(now)
  }
  /** 浏览器焦点变了（鼠标点、程序 focus、Tab 键）：记住每页的位置和弹窗外最后一个控件。 */
  focused(element: HTMLElement) {
    this.seen = element
    if (this.held && this.held.input !== element) this.held = null   // 焦点走了：放下（改的已经生效）
    if (this.editing && this.editing.field !== element) this.endEdit('commit')   // 焦点走了 = 确认
    if (this.carrying && this.carrying !== element) this.carrying = null
    if (this.parked && element !== this.parked) this.parked = null
    this.stood(element)
    const place = this.placeOf(element)
    if (place) this.memory.set(place, element)
    if (this.typing && this.typing !== element) this.typing = null
    if (this.clicked === element) { this.clicked = null; if (this.enterTyped(element)) return }
    // TASTE-204: a box that opens already being edited (an exact number typed into a value row).
    // M2: a small box opened from the controller (标签行的「新标签」) is being edited from the start, with the controller's
    // ordinary mappings (voice input), like one entered with ✕.
    if (element.getAttribute('data-pad-open') === 'edit' && isField(element) && this.editing?.field !== element) { this.reportKind(); this.beginEdit(element, this.lastSource); return }
    if (element.hasAttribute('data-pad-open') && isField(element) && this.editing?.field !== element) { this.editing = { field: element, pad: false }; this.typing = element }
    this.reportKind()
    this.host.changed()
  }
  /** Remembers where a control stands (a menu's items are the control's that opened it). */
  private stood(element: HTMLElement) {
    if (element.closest('[data-pad-menu], [role="menu"]')) return
    const around: Element[] = []
    for (let node = element.parentElement; node && node !== this.doc.body; node = node.parentElement) around.push(node)
    this.lastIn.set(element.closest('dialog, [role="dialog"]') ?? this.doc, { element, identity: identityOf(element), page: this.pageName(), box: boxOf(element), around })
  }
  /**
   * UI-0.6.1: the page took the focused control away under the controller: a row removed, a button that switched itself
   * off once pressed, a block drawn anew for another Agent. The browser drops the focus then, and the next direction would
   * start again from the page's tabs, ○ would leave nothing. It goes to the same control drawn again, else to the one
   * now nearest to where it stood, from the inside out; a control switched off keeps it (it says why). Silent: the press
   * that did it had its cue. False when there is nowhere to go, or nothing was lost.
   */
  regain(): boolean {
    const active = this.current(), now = active?.closest('[hidden], [inert]') ? null : active
    if (now && !(now as HTMLButtonElement).disabled) {
      if (this.parked === now) { this.parked = null; this.own(() => now.focus({ preventScroll: true })); this.host.changed() }   // on again
      return false
    }
    if (now) { if (this.parked !== now) this.park(now); return true }
    const scope = this.scope(), top = this.topDialog(), last = this.lastIn.get(top ?? this.doc)
    const put = (element: HTMLElement | null | undefined) => {
      if (!element) return false
      if ((element as HTMLButtonElement).disabled) this.park(element)
      else { this.own(() => element.focus({ preventScroll: true })); this.stood(element); this.reportKind(); this.host.changed() }
      return true
    }
    const inside = (root: ParentNode) => [...root.querySelectorAll<HTMLElement>(focusableSelector)].filter(element => element !== root && canStop(element) && this.inScope(element) && !(tabBarOf(element) && root === scope))
    // A list or a dialog the page opened without putting the focus in it.
    if (scope !== this.doc && (!last || scope !== top)) return put(inside(scope).find(element => element.getAttribute('aria-selected') === 'true' && !isDisabled(element)) ?? inside(scope).find(element => !isDisabled(element)))
    if (!last) return top ? put(top.querySelector<HTMLElement>('[autofocus]') ?? inside(top)[0]) : false
    if (last.element.isConnected && canStop(last.element) && this.inScope(last.element)) return put(last.element)
    if (!top && last.page !== this.pageName()) return put(this.remembered() ?? this.selectedTab())
    const near = (elements: HTMLElement[]) => {
      const on = elements.filter(element => !isDisabled(element))
      return closestTo(last.box.left + last.box.width / 2, last.box.top + last.box.height / 2, (on.length ? on : elements).map(element => ({ item: element, box: boxOf(element) })))
    }
    const twins = inside(scope).filter(element => identityOf(element) === last.identity)
    if (twins.length) return put(near(twins))
    for (const root of last.around) if (root.isConnected && (scope === this.doc || (scope as Element).contains(root))) { const next = near(inside(root)); if (next) return put(next) }
    return put(near(inside(scope)) ?? this.selectedTab())
  }
  /** What it stood on is on another page than the one shown now. */
  elsewhere(): boolean { const last = this.lastIn.get(this.topDialog() ?? this.doc); return !!last && last.page !== this.pageName() }
  /** Stands on a control that is switched off: the browser cannot focus it, the engine remembers it. */
  private park(element: HTMLElement) {
    this.parked = element
    ;(this.doc.activeElement as HTMLElement | null)?.blur?.()
    this.stood(element); this.reportKind(); this.host.changed()
  }
  /** 弹窗关了：回到打开它的那个控件（5.4）。 */
  dialogClosed() {
    const current = this.current()
    if (current && !current.closest('dialog:not([open])')) return
    const top = this.topDialog()
    const back = this.lastIn.get(top ?? this.doc)?.element
    if (!back?.isConnected || (top && !top.contains(back))) return
    this.own(() => back.focus({ preventScroll: true }))
    this.host.changed()
  }
  /** 收起（padMode 关、窗口离开前台）。 */
  /** 练习区上按 ✕：告诉 Swift 'native'。 */
  private enterNative(area: HTMLElement) {
    this.native = area; this.lastKind = 'native'
    this.say('open')
    this.host.focusKind('native')
    this.host.changed()
  }
  /** UNIFY：进入编辑。手柄进来的告诉 Swift 'edit'；键盘的只是开始打字。 */
  private beginEdit(field: HTMLElement, source: PadSource) {
    this.editing = { field, pad: source === 'pad' }
    this.typing = field
    this.say('open')
    if (source === 'pad') { this.native = field; this.lastKind = 'edit'; this.host.focusKind('edit') }
    // 光标放到最后，接着原来的字打。
    const box = field as HTMLInputElement
    try { box.setSelectionRange?.(box.value.length, box.value.length) } catch { /* 有的输入类型不支持 */ }
    this.host.changed()
  }
  /** 确认（生效）或放弃（回到进入前的值）：告诉积木，手柄回到界面模式，焦点留在这个框上。 */
  endEdit(how: 'commit' | 'cancel', cue = true) {
    const editing = this.editing
    if (!editing) return false
    this.editing = null
    if (this.typing === editing.field) this.typing = null
    const there = editing.field.isConnected   // a box the keyboard already closed (its own Enter or Esc) says nothing more
    if (there) editing.field.dispatchEvent(new CustomEvent('padedit', { detail: how, bubbles: true }))
    if (cue && there) this.say(how === 'commit' ? 'activate' : 'close', this.pan(editing.field))
    if (this.native === editing.field) { this.native = null; this.lastKind = null; this.reportKind() }
    this.host.changed()
    // A box opened in place goes away when it is done (「新标签」): the focus is back on what opened it.
    this.later(() => { this.catchUp(); this.host.changed() })
    return true
  }
  /** 自己判断离开了练习区（Esc、换页、这块被收起）：再报一次现在的种类，Swift 回到界面模式。 */
  leaveNative() {
    if (!this.native) return
    if (this.editing?.field === this.native) { this.endEdit('commit', false); return }
    if (this.typing === this.native) this.typing = null
    this.native = null; this.lastKind = null
    this.reportKind()
    this.host.changed()
  }
  /** Swift 重新进了界面模式（窗口回到前台等）：它已经不在练习区了，下一次照常报种类。 */
  modeReset() {
    // Still editing a box (the window came back to the front): say so again, so the app returns to the ordinary mappings.
    const field = this.editing?.pad ? this.editing.field : null
    if (field?.isConnected && this.doc.activeElement === field) { this.native = field; this.lastKind = 'edit'; this.host.focusKind('edit'); return }
    this.native = null; this.lastKind = null; this.reportKind()
  }
  hide() { this.visible = false; this.parked = null; this.host.changed() }
  /** M2: a surface the controller opened (the memo panel's form) shows its focus and keys from the start. */
  show() { if (this.visible) return; this.visible = true; this.host.changed() }

  /** 唯一的处理函数：键盘模拟和手柄事件都走这里。返回 true = 这个键被用掉了。 */
  handle(key: PadInput, { repeat = false, source = 'keyboard' as PadSource } = {}): boolean {
    this.lastSource = source
    if (!directions.has(key)) this.wallRepeat = false
    let current = this.current()
    // 新开的弹窗、展开的列表：焦点还在外面时先放进去（3.11）。
    const layer = this.doc.querySelector<HTMLElement>('[data-pad-menu]') ?? this.topDialog()
    if (layer && !this.inScope(current)) {
      const first = layer.querySelector<HTMLElement>('[autofocus], [role="option"][aria-selected="true"]:not(:disabled)') ?? this.maybeStops(null).find(element => shown(element) && !(layer.hasAttribute('data-pad-menu') && isDisabled(element)))
      if (first) { this.visible = true; this.focus(first); return true }
    }
    // 第一下只让焦点框出来（5.8）；页签、△ 这些全局键照常。
    const global = key === 'prevTab' || key === 'nextTab' || key === 'prevSection' || key === 'nextSection' || key === 'home' || key === 'primary'
    if (!this.visible) {
      this.visible = true
      this.host.changed()
      // A box being edited (clicked into with the mouse): ✕ / ○ confirm / give up at once. So does a box that is itself the
      // control (AIDA's): its caret already says where the keys go.
      const writing = !!current && current === this.doc.activeElement && kindOf(current) === 'widget' && isTextField(current)
      if (current && !global && !writing && !(this.editing?.field === current && source === 'pad' && (key === 'confirm' || key === 'back'))) { this.reportKind(); return true }
    }
    if (!current && !global) {
      if (this.regain()) return true
      const start = this.selectedTab() ?? this.maybeStops(null).find(shown)
      if (start) this.focus(start)
      return true
    }
    current = this.current()
    // UNIFY：编辑中。手柄只会发来确认 / 返回（别的键是平常映射）；翻页键先确认再翻。
    if (this.editing) {
      if (key === 'confirm' && source === 'pad') { this.endEdit('commit'); return true }
      if (key === 'back') { this.endEdit('cancel'); return true }
      if (global || source === 'pad') this.endEdit('commit', false)
    }
    if (current && this.carrying === current && key !== 'prevTab' && key !== 'nextTab' && key !== 'prevSection' && key !== 'nextSection' && key !== 'home') return this.carried(key, current, source)
    // A widget (data-pad-widget) takes the keys it wants first; the rest go on as usual (↑ ↓ leave it when it is idle).
    if (current && kindOf(current) === 'widget' && !isDisabled(current) && (directions.has(key) || key === 'confirm' || key === 'back' || key === 'primary' || key === 'options')) {
      const event = new CustomEvent('padkey', { cancelable: true, detail: { key, repeat } })
      current.dispatchEvent(event)
      if (event.defaultPrevented) { this.host.changed(); return true }
    }
    if (current && !directions.has(key)) this.stood(current)   // as it stands now: the press may take it away
    switch (key) {
      case 'up': case 'down': case 'left': case 'right': return this.move(key, repeat, source)
      case 'confirm': return this.confirm(current!, source)
      case 'back': return this.back(current, source)
      case 'primary': return this.primary()
      case 'options': return this.options(current)
      case 'prevTab': case 'nextTab': return this.switchTab(key === 'prevTab' ? -1 : 1)
      case 'prevSection': case 'nextSection': return this.switchSection(key === 'prevSection' ? -1 : 1, source)
      case 'home': return this.home()
    }
  }

  /**
   * UI-0.6.1 · Where the directions can go from `current`. What a scroll area hides past its edge has a box too, behind
   * whatever is pinned over or under the area: from outside it only what it shows counts (one that shows no control at all
   * is taken as it stands). `areas`: the scroll areas `current` is in, from the inside out.
   */
  private around(current: HTMLElement): { others: Candidate[]; areas: HTMLElement[] } {
    const areasOf = scrollAreas(this.doc), areas = areasOf(current), edges = new Map<HTMLElement, Box>(), showing = new Set<HTMLElement>()
    const all = this.maybeStops(current).filter(element => element !== current).map(element => {
      const box = boxOf(element)
      const other = areasOf(element).filter(area => !areas.includes(area))
      const hiding = other.find(area => { let edge = edges.get(area); if (!edge) edges.set(area, edge = boxOf(area)); return !meets(box, edge) })
      if (!hiding) for (const area of other) showing.add(area)
      return { item: element, box, hiding }
    })
    return { others: all.filter(({ hiding }) => !hiding || !showing.has(hiding)), areas }
  }
  /**
   * UI-0.6.1 · What stands beside a row of segments: on its own line, else beside what the row is in, from the inside out
   * (the next column of a wide drawer). A row above or below that merely reaches further that way is not beside it.
   */
  private beside(row: Element, segments: HTMLElement[], current: HTMLElement, direction: 'left' | 'right'): HTMLElement | null {
    const others = this.around(current).others.filter(({ item }) => !row.contains(item))
    for (let root: Element | null = row; root; root = root.parentElement) {
      const band = root === row ? around(segments.map(boxOf)) : boxOf(root)
      const next = nearest(boxOf(current), direction, others.filter(({ box }) => box.top < band.top + band.height && box.top + box.height > band.top
        && (direction === 'left' ? box.left + box.width <= band.left + 1 : box.left >= band.left + band.width - 1)), shown)
      if (next) return next
    }
    return null
  }
  private move(direction: PadDirection, repeat: boolean, source: PadSource): boolean {
    const current = this.current()!
    if (this.typing === current) {
      // 手柄在输入中按方向：先结束输入再走。键盘在输入中按方向 = 移动光标，不会到这里。
      this.endTyping(source)
    }
    const kind = kindOf(current)
    const horizontal = direction === 'left' || direction === 'right'
    // Radix 菜单自己处理方向键；手柄事件转成同样的按键给它。
    if (kind === 'menuitem') { this.forward(current, direction === 'up' ? 'ArrowUp' : direction === 'down' ? 'ArrowDown' : direction === 'left' ? 'ArrowLeft' : 'ArrowRight', source); this.say('select', this.pan(current)); return true }
    // 第二版：只有拿起来的数字框才用 ← → 改值；没拿起时 ← → 照常移焦点。拿起时 ↑ ↓ 先放下再走。
    if (this.held?.input === current) {
      if (horizontal) return this.nudge(current as HTMLInputElement, direction === 'left' ? -1 : 1, repeat)
      this.held = null
    }
    if (horizontal && kind === 'value') {
      if (isDisabled(current)) { this.say('deny'); return true }
      const step = direction === 'left' ? -1 : 1
      const event = new CustomEvent('padadjust', { cancelable: true, detail: { step, repeat } })
      current.dispatchEvent(event)
      if (!event.defaultPrevented) { this.wall(direction, repeat); return true }
      this.wallRepeat = false
      this.say('detent', step * 0.3)
      this.host.changed()
      return true
    }
    if (horizontal && kind === 'tab') {
      // UNIFY：条上 ← → 换页，走到头绕回去；按住连发时到头停住。
      const tabs = [...tabBarOf(current)!.querySelectorAll<HTMLElement>('[role="tab"]')]
      const next = this.turn(tabs, tabs.indexOf(current), direction === 'left' ? -1 : 1, repeat)
      if (!next) { this.wall(direction, repeat); return true }
      this.wallRepeat = false
      next.tab.click()
      // TASTE-406：在条上 ← → 也是翻页 / 换小分页，配同一个提示。
      const turned = tabBarOf(current)!.hasAttribute('data-pad-tabs') ? 'page' : 'section'
      this.say(next.wrapped ? 'edge' : turned, wallPan(direction))
      this.followTab(next.tab)
      return true
    }
    if (horizontal && kind === 'segment') {
      const row = current.closest('[data-pad-segments], [role="tablist"]')
      const segments = row ? [...row.querySelectorAll<HTMLElement>(focusableSelector)].filter(canStop) : []
      const next = segments[segments.indexOf(current) + (direction === 'left' ? -1 : 1)]
      if (next) { this.arrive(next); return true }
      const aside = row && !repeat ? this.beside(row, segments, current, direction) : null
      if (!aside) { this.wall(direction, repeat); return true }
      this.wallRepeat = false
      this.arrive(aside); return true
    }
    if (direction === 'down' && kind === 'tab') {
      const remembered = this.remembered()
      if (remembered) { this.arrive(remembered); return true }
    }
    if (kind === 'option' && current.closest('[data-pad-menu]')) {
      // UI-0.6.1: a list is walked from one choice to the next: what cannot be chosen now is read there (it says why) and
      // passed over, as in the system's own menus. Stopping on it left the list with no highlight and ✕ with nothing to do.
      const options = this.stops(current).filter(option => option === current || !isDisabled(option))
      const next = options[options.indexOf(current) + (direction === 'up' ? -1 : direction === 'down' ? 1 : 0)]
      if (!horizontal && next && next !== current) { this.arrive(next); return true }
      this.wall(direction, repeat); return true
    }
    const { others, areas } = this.around(current)
    const from = boxOf(current)
    const width = this.doc.documentElement.clientWidth || window.innerWidth, height = this.doc.documentElement.clientHeight || window.innerHeight
    const offscreen = current !== this.revealed && (from.top + from.height < 0 || from.top > height || from.left + from.width < 0 || from.left > width)
    let next: HTMLElement | null
    // 5.6：焦点被右摇杆滚出屏幕后，从屏幕上离原位置最近的控件开始。
    // UI-0.6.1: a drawer still sliding in has all of its controls off the window's edge: they are walked as they stand to each other.
    const onscreen = offscreen ? others.filter(({ box }) => box.top + box.height > 0 && box.top < height && box.left + box.width > 0 && box.left < width) : []
    if (onscreen.length) {
      next = closestTo(Math.min(Math.max(from.left, 0), width), Math.min(Math.max(from.top, 0), height), onscreen, shown)
    } else {
      // UI-0.6.1: ← → from a list go to the detail beside it, however far up or down its controls stand, before the page tabs.
      const beside = horizontal && current.closest('[data-pad-list]')?.parentElement?.querySelector(':scope > [data-pad-detail]')
      next = (beside ? nearest(from, direction, others.filter(({ item }) => beside.contains(item)), shown) : null) ?? nearest(from, direction, others, shown)
      // UI-0.6.1: what is still to be scrolled to comes before what is pinned at that edge (a panel's 「完成」, a list's toolbar).
      for (const area of areas) {
        const pin = next && pinnedIn(next, area)
        if (next && area.contains(next) && (!pin || pin.contains(current))) break
        const edge = pin ? upTo(boxOf(pin), direction) : boxOf(area)
        const more = nearest(from, direction, others.filter(({ item, box }) => area.contains(item) && !pin?.contains(item) && passes(box, edge, direction)), shown)
        if (more) { next = more; break }
      }
    }
    // ST-15: the page tabs stand in the top bar's own row (SHAPE-09), beside its corner (lock, notice count, refresh), and
    // ← → on them turn the page: ↑ from the page tabs, with nothing above them, goes into that corner, nearest first.
    if (!next && direction === 'up' && kind === 'tab' && tabBarOf(current)?.hasAttribute('data-pad-tabs')) {
      const bar = current.closest('header')
      next = bar ? closestTo(from.left + from.width, from.top, others.filter(({ item }) => bar.contains(item) && !tabBarOf(item)), shown) : null
    }
    if (!next) { this.wall(direction, repeat); return true }
    this.wallRepeat = false
    this.arrive(next)
    return true
  }

  /** 翻页的下一页：两头循环（`wrapped`）；连发（按住）到头不绕，返回 null。只有一页时也是 null。 */
  private turn(tabs: HTMLElement[], at: number, step: -1 | 1, repeat = false): { tab: HTMLElement; wrapped: boolean } | null {
    if (tabs.length < 2 || at < 0) return null
    const to = at + step, wrapped = to < 0 || to >= tabs.length
    if (wrapped && repeat) return null
    return { tab: tabs[(to + tabs.length) % tabs.length], wrapped }
  }
  /** 在条上换了页：焦点跟到新的那个页签上（页面换过以后）。 */
  private followTab(tab: HTMLElement) {
    const land = () => { if (tab.isConnected && tab.getAttribute('aria-selected') === 'true') this.focus(tab); else this.host.changed() }
    if (tab.getAttribute('aria-selected') === 'true') land()
    else if (typeof requestAnimationFrame === 'function') requestAnimationFrame(land); else land()
  }

  private remembered(): HTMLElement | null {
    const name = this.placeOf(this.doc.querySelector('[data-pad-page] [data-pad-section]:not([hidden])') ?? this.pageRoot())
    const element = name ? this.memory.get(name) : null
    return element?.isConnected && canStop(element) ? element : this.firstOfPage()
  }

  /** 数字框、滑块 ← → 加减一格（3.8、3.9）。 */
  private nudge(input: HTMLInputElement, sign: 1 | -1, repeat: boolean): boolean {
    const value = Number(input.value)
    if (!Number.isFinite(value)) { this.say('deny'); return true }
    const decimals = (input.value.split('.')[1] ?? '').length
    const declared = Number(input.dataset.padStep ?? (input.type === 'range' ? input.step || 1 : NaN))
    const step = Number.isFinite(declared) && declared > 0 ? declared : decimals ? 10 ** -decimals : Math.max(1, 10 ** (String(Math.trunc(Math.abs(value))).length - 2))
    const min = Number(input.dataset.padMin ?? input.min ?? ''), max = Number(input.dataset.padMax ?? input.max ?? '')
    let next = value + sign * step
    const places = Math.max(decimals, (String(step).split('.')[1] ?? '').length)
    next = Math.round(next * 10 ** places) / 10 ** places
    const low = input.min !== '' || input.dataset.padMin !== undefined ? min : -Infinity, high = input.max !== '' || input.dataset.padMax !== undefined ? max : Infinity
    if (next < low || next > high) {
      if (value !== low && value !== high) next = Math.min(high, Math.max(low, next))
      else { this.wall(sign < 0 ? 'left' : 'right', repeat); return true }
    }
    setValue(input, places ? next.toFixed(places) : String(next))
    this.wallRepeat = false
    this.say('detent', sign * 0.3)
    return true
  }

  private endTyping(_source: PadSource) {
    this.typing = null
  }

  private confirm(current: HTMLElement, source: PadSource): boolean {
    const kind = kindOf(current)
    if (isDisabled(current)) { this.say('deny'); return true }
    const practice = current.closest<HTMLElement>('[data-pad-keyboard="native"]')
    if (practice) { this.enterNative(practice); return true }   // 练习区里哪一处按 ✕ 都是进去开始练（场景会把焦点放进里面的输入框）
    if (current.hasAttribute('data-pad-hold')) { this.carrying = current; this.say('open'); this.host.changed(); return true }
    if (kind === 'group') {
      const inside = [...current.querySelectorAll<HTMLElement>(focusableSelector)].filter(element => canStop(element) && this.groupOf(element, this.scope()) === current)
      const marked = current.querySelector<HTMLElement>('[data-pad-current]')
      const target = (marked && inside.includes(marked) ? marked : null) ?? inside.find(element => element.getAttribute('aria-pressed') === 'true') ?? inside[0]
      if (!target) { this.say('deny'); return true }
      this.focus(target); this.say('open'); return true
    }
    if (kind === 'select') { this.open(current); return true }
    if (kind === 'number' || kind === 'slider') {
      if (this.held?.input === current) { this.held = null; this.say('close') }
      else { this.held = { input: current as HTMLInputElement, value: (current as HTMLInputElement).value }; this.say('open') }
      this.host.changed(); return true
    }
    if (isField(current)) {
      if (this.editing?.field === current) return false   // 键盘在编辑中按回车：交给输入框（确认，多行框里是换行）
      this.beginEdit(current, source)
      return true
    }
    if (kind === 'text') {
      // 手柄进文字框 = 回到平常映射：十字键移光标、△ 退格、L1 宏层编辑；不自动开语音。
      // 鼠标 / 键盘可能已经开始输入，或窗口恢复时清除了 native；手柄确认仍须完成交接。
      if (source === 'pad' && this.native !== current) {
        this.typing = current
        this.enterNative(current)
        return true
      }
      if (this.typing === current) return false
      this.typing = current
      this.say('focus')
      this.host.changed()
      return true
    }
    if (kind === 'tab') {
      const remembered = this.remembered()
      if (remembered) { this.arrive(remembered) } else this.say('deny')
      return true
    }
    if (kind === 'menuitem') { this.forward(current, 'Enter', source); this.say('activate', this.pan(current)); return true }
    if (current.hasAttribute('data-pad-r2')) { this.open(current); return true }
    this.press(current, 'activate')
    return true
  }
  /** M2: opens a list's head (✕, or R2 pulled to the bottom): `open`, then the list puts the focus inside itself. */
  private open(head: HTMLElement) {
    this.say('open', this.pan(head))
    head.click()
    // The list (a dropdown, SHAPE-06) puts the focus inside itself once it has rendered.
    this.later(() => { this.catchUp(); this.host.changed() })
    this.host.changed()
  }
  private later(run: () => void) { if (typeof requestAnimationFrame === 'function') requestAnimationFrame(run); else run() }
  /** 按下以后开了弹窗就播「打开」；自己画的弹窗（不是 `<dialog>`，没有 close 事件）没了，就回到打开它的控件（5.4）。 */
  private afterAction(before: HTMLElement | null) {
    const check = () => {
      this.catchUp()
      const after = this.topDialog()
      if (after && after !== before && !this.spoken) this.say('open')
      else if (before && !before.isConnected) this.dialogClosed()
      this.host.changed()   // BELL-EXIT：按下以后页面才变（铃铛按下、换页），提示条跟着重写
    }
    if (typeof requestAnimationFrame === 'function') requestAnimationFrame(check); else check()
  }
  /** 转发时为 true：外层的键盘监听不要再拦自己发出的按键。 */
  forwarding = false
  /** 手柄事件进 Radix 菜单时转成按键；键盘本来就会到它那里（`always`：原来的按键已被拦下，也要转）。 */
  private forward(element: HTMLElement, key: string, source: PadSource, always = false): boolean {
    if (source !== 'pad' && !always) return false
    this.forwarding = true
    try { return !element.dispatchEvent(new KeyboardEvent('keydown', { key, code: key, bubbles: true, cancelable: true })) } finally { this.forwarding = false }
  }
  /** 拿起来的 `data-pad-hold` 控件：按键转给它（声音由它播）；它不要的 ✕ / ○ 是放下。 */
  private carried(key: PadInput, current: HTMLElement, source: PadSource): boolean {
    const keys: Partial<Record<PadInput, string>> = { up: 'ArrowUp', down: 'ArrowDown', left: 'ArrowLeft', right: 'ArrowRight', confirm: 'Enter', back: 'Escape', primary: '+', options: 'Delete' }
    const handled = keys[key] ? this.forward(current, keys[key]!, source, true) : false
    if (!handled && (key === 'confirm' || key === 'back')) { this.carrying = null; this.say('close') }
    else if (!handled && (key === 'primary' || key === 'options')) this.say('deny')
    this.host.changed()
    // 控件改了自己的提示（data-pad-hold）以后再画一次提示条。
    if (typeof requestAnimationFrame === 'function') requestAnimationFrame(() => this.host.changed())
    return true
  }

  /** 返回的顺序，一次一层：放弃编辑 → 收起 → 退出分组 → （弹窗）取消 → 回到小分页条 → 回到页签 → 碰壁。 */
  private back(current: HTMLElement | null, source: PadSource): boolean {
    if (current && this.typing === current) { this.endTyping(source); this.say('close'); this.host.changed(); return true }
    if (this.held && this.held.input === current) {
      const { input, value } = this.held
      this.held = null
      if (input.value !== value) setValue(input, value)
      this.say('close'); this.host.changed(); return true
    }
    // 第二版：展开的行，○ 回到行头并收起（design-v2 第一条）。
    const row = current?.closest<HTMLElement>('[data-pad-row][data-expanded="true"]')
    const head = row?.querySelector<HTMLElement>('[data-pad-row-head]')
    if (row && head && !this.topDialog()) {
      if (current !== head) this.focus(head)
      row.dispatchEvent(new Event('pad-row-close', { bubbles: true }))
      this.say('close'); this.host.changed(); return true
    }
    if (current && kindOf(current) === 'menuitem') { this.forward(current, 'Escape', source); this.say('close'); return source === 'pad' }
    // 页面里展开的选择面板（技能轮的图标网格）自己用 Esc 收起：照样发一个 Esc 给它。
    if (current?.closest('[data-pad-escape]')) { this.quiet(() => this.forward(current, 'Escape', source, true), 'close', 0, current); this.catchUp(); this.host.changed(); return true }
    const scope = this.scope()
    const group = current && !current.hasAttribute('data-pad-group') ? this.groupOf(current, scope) : null
    if (group) { this.focus(group); this.say('close'); return true }
    const dialog = this.topDialog()
    if (dialog instanceof HTMLDialogElement) {
      // 抽屉已在滑出。吞掉重复返回，避免再次取消和重复播退场提示。
      if (dialog.hasAttribute('data-closing')) return true
      const cancel = new Event('cancel', { cancelable: true })
      dialog.dispatchEvent(cancel)
      if (!cancel.defaultPrevented) dialog.close()
      // 自己有退场动效的弹窗（编辑抽屉）用 data-pad-close-cue 说退场配哪个提示（TASTE-406）。
      this.say(closeCue(dialog)); this.afterAction(dialog); return true   // 页面自己关（卸掉）时没有 close 事件
    }
    // 自己画的弹窗各自用 Esc 关：照样发一个 Esc 给它。
    if (dialog) { this.forward(current && dialog.contains(current) ? current : dialog, 'Escape', source, true); this.say(closeCue(dialog)); this.afterAction(dialog); return true }
    // blocks-followups：左清单右详情（ListDetail）里，从详情按 ○ 先回到清单里开着的那一行（aria-current），没标记就回到清单第一站。
    const detail = current?.closest('[data-pad-detail]')
    const list = detail?.parentElement?.querySelector<HTMLElement>(':scope > [data-pad-list]')
    if (list) {
      const row = [...list.querySelectorAll<HTMLElement>('[aria-current="true"]')].find(canStop) ?? [...list.querySelectorAll<HTMLElement>(focusableSelector)].find(canStop)
      if (row) { this.arrive(row); return true }
    }
    // BELL-EXIT：顶栏开关打开的一页（铃铛的提醒中心）不在页签里，没有页签可回：○ 按开关关上它，焦点回到开关。
    const opener = this.opener()
    if (opener) {
      this.say('close', this.pan(opener))
      this.own(() => opener.focus({ preventScroll: true }))
      opener.click(); this.host.changed()
      // 页面收到 click 以后才换页、开关才弹起：下一帧再写一次提示条（○ 不再是「关闭」）。
      if (typeof requestAnimationFrame === 'function') requestAnimationFrame(() => this.host.changed())
      return true
    }
    // UNIFY：○ 一次只退一层——内容 → 小分页条（有的话）→ 顶上页签。
    const section = this.sectionTab()
    if (section && current && !tabBarOf(current)) { this.arrive(section); return true }
    const tab = this.selectedTab()
    if (tab && tab !== current) { this.arrive(tab); return true }
    if (!tab) {
      const leave = this.doc.querySelector<HTMLElement>('[data-pad-back]')
      if (leave && !isDisabled(leave)) { this.say('close'); leave.click(); return true }
    }
    this.wall(null, false)
    return true
  }

  private primary(): boolean {
    if (this.host.undo()) { this.say('close'); return true }
    const scope = this.scope()
    // PF-01: a primary on a board the walk skips (data-pad-primary="unwalked") is pressed all the same while it is shown.
    const button = [...scope.querySelectorAll<HTMLElement>('[data-pad-primary]')]
      .filter(element => canStop(element) || element.dataset.padPrimary === 'unwalked' && shown(element) && !element.closest('[hidden], [inert], [aria-hidden="true"]')).at(-1)
    if (!button && !this.topDialog() && this.host.draft?.()) { this.say('activate'); return true }
    if (!button || isDisabled(button)) { this.say('deny'); return true }
    this.press(button, (button.dataset.padCue as PadCue | undefined) ?? 'activate')
    return true
  }

  private options(current: HTMLElement | null): boolean {
    const row = current?.closest<HTMLElement>('[data-pad-options]')
    if (!row || (current && isDisabled(current))) { this.say('deny'); return true }
    const event = new CustomEvent('padoptions', { cancelable: true })
    // A popover it opens or shuts plays its own cue (`quiet`).
    const open = () => row.querySelectorAll('details[data-pad-toggle-cue][open]').length, before = open()
    this.spoken = false
    row.dispatchEvent(event)
    if (!event.defaultPrevented) this.say('deny')
    else if (!this.spoken && open() === before) this.say('open')
    return true
  }

  private switchTab(step: -1 | 1): boolean {
    if (this.scope() !== this.doc) { this.say('deny'); return true }
    const tabs = this.tabs(), selected = this.selectedTab()
    if (!tabs.length || !selected) { this.say('deny'); return true }
    // UNIFY：按一下就翻，两头循环；绕回去那一下是「到头」（edge），平常是「翻页」（page，和翻页动效一样 300ms，TASTE-406）。
    const next = this.turn(tabs, tabs.indexOf(selected), step)
    if (!next) { this.wall(step < 0 ? 'left' : 'right', false); return true }
    next.tab.click()
    this.say(next.wrapped ? 'edge' : 'page', step < 0 ? -0.6 : 0.6)
    this.afterSwitch(next.tab)
    return true
  }
  /** 第二版 L2 / R2：翻这一页的小分页；到头碰壁，这一页没有小分页播「拒绝」。弹窗、菜单开着时不翻。 */
  private switchSection(step: -1 | 1, source: PadSource): boolean {
    if (this.scope() !== this.doc) { this.say('deny'); return true }
    // M2：焦点在一张列表的题头上（data-pad-r2）：R2 是拉开它（Swift 那边按到底才发来，扳机上是抽屉的阻力）。
    const head = this.current()
    if (step > 0 && head?.hasAttribute('data-pad-r2')) {
      if (isDisabled(head)) { this.say('deny'); return true }
      this.open(head); return true
    }
    // 扳机工作台：曲线拿起来时扳机在试手感，安静地不翻（没有提示声，免得盖过扳机）；○ 放下曲线后 L2 / R2 照常翻。
    // 没拿起时页面不把效果送到扳机（`padhold`），所以 L2 / R2 没有阻力，按一下就翻。
    const current = this.current()
    if (current && this.carrying === current && current.closest('[data-pad-triggers="feel"]')) return true
    // TASTE-213：拿起来的取色器（data-pad-triggers="value"）：L2 / R2 调明暗，发 PageDown / PageUp 给它，不翻小分页。
    if (current && this.carrying === current && current.closest('[data-pad-triggers="value"]')) { this.forward(current, step < 0 ? 'PageDown' : 'PageUp', source, true); this.host.changed(); return true }
    const tabs = this.sectionTabs(), selected = tabs.find(tab => tab.getAttribute('aria-selected') === 'true')
    if (!tabs.length || !selected) { this.say('deny'); return true }
    // B7：这一页自己占着这个扳机（空中作画的 R2）：手柄的这一下是它的，安静地不翻。
    const taken = selected.closest('[data-pad-triggers-taken]')?.getAttribute('data-pad-triggers-taken')?.split(' ') ?? []
    if (source === 'pad' && taken.includes(step < 0 ? 'l2' : 'r2')) return true
    const next = this.turn(tabs, tabs.indexOf(selected), step)
    if (!next) { this.wall(step < 0 ? 'left' : 'right', false); return true }
    this.held = null
    if (this.typing) this.endTyping(source)
    next.tab.click()
    // 翻小分页是「小分页」（section，和小斜片滑过去一样 300ms，往哪边翻声像偏哪边，TASTE-406）；绕回去那一下是「到头」（edge）。
    this.say(next.wrapped ? 'edge' : 'section', step < 0 ? -0.6 : 0.6)
    this.afterSwitch(next.tab)
    return true
  }
  /** 换页以后：回到这一页上次停的位置，没有就落在第一个控件（5.4）。 */
  private afterSwitch(tab: HTMLElement) {
    const land = () => {
      if (tab.getAttribute('aria-selected') !== 'true') return   // 被「放弃修改？」拦住了
      const target = this.remembered()
      this.focus(target ?? tab)
    }
    if (typeof requestAnimationFrame === 'function') requestAnimationFrame(land); else land()
  }

  private home(): boolean {
    if (this.scope() !== this.doc) { this.say('deny'); return true }
    const first = this.tabs()[0]
    if (!first) { this.say('deny'); return true }
    if (first.getAttribute('aria-selected') !== 'true') first.click()
    this.focus(first); this.say('select', -0.6)
    return true
  }

  /** 右摇杆：滚动焦点所在的那一块，不动焦点（4.2、5.6）；每 120px 一下 detent，到头 edge。 */
  scroll(dx: number, dy: number) {
    this.revealed = null   // the right stick moves the page itself: focus scrolled away follows 5.6 again
    if (this.carrying && this.carrying === this.current()) {
      const drag = new CustomEvent('padscroll', { cancelable: true, detail: { dx, dy } })
      this.carrying.dispatchEvent(drag)
      if (drag.defaultPrevented) return
    }
    const target = this.scrollTarget(dy)
    const beforeTop = target.scrollTop, beforeLeft = target.scrollLeft
    target.scrollBy?.({ left: dx, top: dy })
    if (!target.scrollBy) { target.scrollTop += dy; target.scrollLeft += dx }
    const moved = Math.abs(target.scrollTop - beforeTop) + Math.abs(target.scrollLeft - beforeLeft)
    if (moved === 0 && (dx || dy)) {
      if (!this.scrollEdge) { this.scrollEdge = true; this.say('edge') }
      return
    }
    this.scrollEdge = false
    this.followScroll(target)
    // REMIND-WHEEL: a click every `scrollPitch` px, so the clicks come as fast as the page goes, evenly spaced: played as
    // far into the next frame as the mark fell inside this one (Swift: ScrollRatchet).
    const now = Date.now(), frame = Math.min(50, Math.max(0, now - (this.scrolledAt ?? now)))
    this.scrolledAt = now
    this.scrolled += moved
    if (this.scrolled >= scrollPitch) {
      this.scrolled %= scrollPitch
      const wait = (1 - Math.min(1, this.scrolled / moved)) * frame
      if (this.clickedAt === undefined || now + wait - this.clickedAt >= scrollGap) {   // never denser than 20 a second
        this.clickedAt = now + wait
        if (wait < 1) this.say('ratchet'); else setTimeout(() => this.say('ratchet'), wait)
      }
    }
    this.host.changed()
  }
  /** 右摇杆滚哪一块：焦点在装不下的多行输入框里时先滚它自己；它在这个方向已经到头，再推一次才轮到外面那一块。一次推到底不换，换方向重新选。 */
  private scrollTarget(dy: number): HTMLElement {
    const current = this.current(), now = Date.now(), last = this.push, way = Math.sign(dy)
    if (last && last.from === current && now - last.at < pushGap && (!way || way === last.way)) { last.at = now; return last.target }
    const room = current?.tagName === 'TEXTAREA' && scrolls(current)
      && (dy < 0 ? current.scrollTop > 0 : dy > 0 && current.scrollTop + current.clientHeight < current.scrollHeight - 1)
    const target = room ? current as HTMLElement : scrollerOf(current, this.doc)
    this.push = { from: current, target, way, at: now }
    return target
  }
  /** 展开的列表被右摇杆滚动后，焦点跟着留在列表看得见的地方（不然下一下 ↑ ↓ 会把列表拽回去，焦点框画在列表外面）。 */
  private followScroll(list: HTMLElement) {
    const current = this.current()
    if (!current || !list.matches('[data-pad-menu]') || !list.contains(current)) return
    const view = list.getBoundingClientRect(), box = current.getBoundingClientRect()
    if (box.top >= view.top - 1 && box.bottom <= view.bottom + 1) return
    const visible = this.stops(current).filter(element => list.contains(element)).filter(element => {
      const r = element.getBoundingClientRect()
      return r.top >= view.top - 1 && r.bottom <= view.bottom + 1
    })
    const next = box.top < view.top ? visible[0] : visible.at(-1)
    if (!next || next === current) return
    this.own(() => next.focus({ preventScroll: true }))
    this.reportKind()
  }

}

/** 设 React 受控输入框的值：走原生 setter 再发 input 事件，React 的 onChange 才收得到。 */
export function setValue(input: HTMLInputElement, value: string) {
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, value)
  input.dispatchEvent(new Event('input', { bubbles: true }))
  if (input.type === 'range') input.dispatchEvent(new Event('change', { bubbles: true }))
}

/** Its size is asked for first: most of what a control is in has nothing to scroll, and a style costs more. */
function scrolls(node: Element): boolean {
  if (node.scrollHeight <= node.clientHeight && node.scrollWidth <= node.clientWidth) return false
  const { overflowX, overflowY } = getComputedStyle(node)
  return /(auto|scroll)/.test(overflowY + overflowX)
}
/** The scroll areas a control is in, from the inside out. Every element on the way is looked at once per call of this. */
function scrollAreas(doc: Document): (control: Element) => HTMLElement[] {
  const known = new Map<Element, HTMLElement[]>()
  const from = (node: Element | null): HTMLElement[] => {
    if (!node || node === doc.body) return []
    let found = known.get(node)
    if (!found) {
      const outer = node.matches('dialog, [role="dialog"], [data-pad-menu]') ? [] : from(node.parentElement)   // over the page, not in its scroll area
      known.set(node, found = scrolls(node) ? [node as HTMLElement, ...outer] : outer)
    }
    return found
  }
  return control => from(control.parentElement)
}
/** The block pinned inside `area` (a panel's foot, a bar at its top) that a control stands in. */
function pinnedIn(control: Element, area: Element): Element | null {
  let pin: Element | null = null
  if (area.contains(control)) for (let node = control.parentElement; node && node !== area; node = node.parentElement) if (getComputedStyle(node).position === 'sticky') pin = node
  return pin
}
function scrollerOf(element: Element | null, doc: Document): HTMLElement {
  for (let node = element?.parentElement ?? null; node && node !== doc.body; node = node.parentElement) {
    if (scrolls(node)) return node
  }
  return doc.querySelector<HTMLElement>('[data-pad-scroll]') ?? (doc.scrollingElement as HTMLElement | null) ?? doc.documentElement
}

/** `data-pad-hold="lr:选点,confirm:抓住"` → 提示条（最多 3 个）。 */
function holdHints(element: HTMLElement): Hint[] {
  const glyphs = new Set(['confirm', 'back', 'primary', 'options', 'lr', 'ud', 'triggers'])
  const hints = (element.dataset.padHold ?? '').split(',').map(part => part.split(':')).filter(([glyph, label]) => glyphs.has(glyph) && label).map(([glyph, label]) => [glyph, label] as Hint)
  return hints.length ? hints.slice(0, 5) : [['confirm', t('edit.drop.action')]]
}
