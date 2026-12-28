// 第 2 轮样稿：不改现有界面，在它上面加一层手柄焦点。
// 焦点就是浏览器自己的焦点（document.activeElement），所以现有的按钮、开关、下拉、弹窗都不用改写；
// 方向键按位置找下一个控件，确认就是点一下，返回回到页签。真机上这些键由 Swift 发来的导航事件代替。
import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'

export type PadButton = 'up' | 'down' | 'left' | 'right' | 'confirm' | 'back' | 'primary' | 'options' | 'l1' | 'r1' | 'r2' | 'ps'
const keyboard: Record<string, PadButton> = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Enter: 'confirm', Escape: 'back', q: 'l1', e: 'r1', c: 'r2', h: 'ps', t: 'primary', o: 'options' }

const focusable = 'button, [role="tab"], [role="switch"], input:not([type="hidden"]), select, textarea, a[href], summary, [tabindex]:not([tabindex="-1"])'

export function visible(element: HTMLElement): boolean {
  if (element.closest('[aria-hidden="true"], [inert], [data-pad-skip], .sr-only')) return false
  if ((element as HTMLButtonElement).disabled) return false
  const box = element.getBoundingClientRect()
  if (box.width < 2 || box.height < 2) return false
  const style = getComputedStyle(element)
  return style.visibility !== 'hidden' && style.display !== 'none'
}

/** 弹窗打开时只在弹窗里找（焦点锁在弹窗内）。 */
function scope(): ParentNode {
  const dialogs = [...document.querySelectorAll<HTMLDialogElement>('dialog[open]')]
  return dialogs.at(-1) ?? document
}
/** 3D 手柄图里按钮很多：焦点在图外时，整张图只算一站（第 17 条），✕ 进去，○ 出来。 */
const stageOf = (element: Element | null) => element?.closest<HTMLElement>('.controller-stage') ?? null
function candidates(current: HTMLElement | null) {
  const inside = current?.classList.contains("controller-stage") ? null : stageOf(current)   // 停在整张图上时算在图外
  const list = [...scope().querySelectorAll<HTMLElement>(focusable)].filter(visible)
  if (inside) return list.filter(element => inside.contains(element))
  const stage = scope() === document ? document.querySelector<HTMLElement>('.controller-stage') : null
  const rest = list.filter(element => !stageOf(element))
  if (stage && visible(stage)) { stage.tabIndex = -1; rest.push(stage) }
  return rest
}

/** 数字框：← → 直接加减（第 16 条）。步长按现在的小数位定；PADUI 实现时每个参数写明自己的步长和范围。 */
function nudge(input: HTMLInputElement, sign: 1 | -1) {
  const value = Number(input.value)
  if (!Number.isFinite(value)) return false
  const decimals = (input.value.split('.')[1] ?? '').length
  const step = decimals ? 10 ** -decimals : Math.max(1, 10 ** (String(Math.trunc(Math.abs(value))).length - 2))
  const next = Math.max(0, Math.round((value + sign * step) * 10 ** decimals) / 10 ** decimals)
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, decimals ? next.toFixed(decimals) : String(next))
  input.dispatchEvent(new Event('input', { bubbles: true }))
  return true
}

/** 按方向找最近的控件：主方向的距离，加上偏离这条线的距离（偏离算三倍，避免斜着跳）。 */
export function nearest(from: DOMRect, direction: 'up' | 'down' | 'left' | 'right', list: { element: HTMLElement; box: DOMRect }[]) {
  const vertical = direction === 'up' || direction === 'down'
  let best: HTMLElement | null = null, bestScore = Infinity
  for (const { element, box } of list) {
    const ahead = direction === 'down' ? box.top - from.bottom : direction === 'up' ? from.top - box.bottom
      : direction === 'right' ? box.left - from.right : from.left - box.right
    const centre = direction === 'down' ? box.top + box.height / 2 > from.top + from.height / 2 + 1
      : direction === 'up' ? box.top + box.height / 2 < from.top + from.height / 2 - 1
      : direction === 'right' ? box.left + box.width / 2 > from.left + from.width / 2 + 1
      : box.left + box.width / 2 < from.left + from.width / 2 - 1
    if (!centre || ahead < -from[vertical ? 'height' : 'width'] / 2) continue
    const gap = vertical ? Math.max(0, box.left - from.right, from.left - box.right) : Math.max(0, box.top - from.bottom, from.top - box.bottom)
    const score = Math.max(0, ahead) + gap * 3
    if (score < bestScore) { bestScore = score; best = element }
  }
  return best
}

export const panOf = (element: Element | null) => {
  if (!element) return 0
  const box = element.getBoundingClientRect()
  return Math.round(((box.left + box.width / 2) / innerWidth * 2 - 1) * 10) / 10
}

type Kind = 'tab' | 'switch' | 'select' | 'number' | 'text' | 'stage' | 'button'
function kindOf(element: Element | null): Kind {
  if (!element) return 'button'
  if (element.getAttribute('role') === 'tab') return 'tab'
  if (element.getAttribute('role') === 'switch' || (element as HTMLInputElement).type === 'checkbox') return 'switch'
  if (element.tagName === 'SELECT') return 'select'
  if (element.classList.contains('controller-stage')) return 'stage'
  if (element.tagName === 'INPUT' && ['decimal', 'numeric'].includes(element.getAttribute('inputmode') ?? '') || (element as HTMLInputElement).type === 'number') return 'number'
  if (element.tagName === 'TEXTAREA' || (element.tagName === 'INPUT' && !['checkbox', 'radio', 'color', 'button'].includes((element as HTMLInputElement).type))) return 'text'
  return 'button'
}
const hintsFor: Record<Kind, [string, string][]> = {
  tab: [['confirm', '打开'], ['lr', '切换页签'], ['dpad', '移动']],
  switch: [['confirm', '打开 / 关闭'], ['back', '回到页签'], ['lr', '切换页签']],
  select: [['confirm', '展开'], ['r2', '扣下展开'], ['back', '回到页签']],
  number: [['lr-pad', '减 / 加'], ['confirm', '输入（语音）'], ['back', '回到页签']],
  stage: [['confirm', '进入手柄图'], ['back', '回到页签'], ['lr', '切换页签']],
  text: [['confirm', '输入（语音）'], ['back', '回到页签'], ['lr', '切换页签']],
  button: [['confirm', '确认'], ['back', '回到页签'], ['lr', '切换页签']],
}

function tabs() {
  const list = document.querySelector('[role="tablist"][aria-label="配置分页"]')
  return list ? [...list.querySelectorAll<HTMLElement>('[role="tab"]')] : []
}

export function PadLayer() {
  const [active, setActive] = useState(false)          // 用过手柄键才显示焦点框；动鼠标就收起
  const [kind, setKind] = useState<Kind>('tab')
  const [ring, setRing] = useState<DOMRect | null>(null)
  const [cues, setCues] = useState<{ id: number; name: string; pan: number }[]>([])
  const counter = useRef(0)
  const cue = (name: string, pan = 0) => {
    const id = ++counter.current
    setCues(list => [...list.slice(-3), { id, name, pan }])
    setTimeout(() => setCues(list => list.filter(item => item.id !== id)), 2000)
  }
  const cueRef = useRef(cue); cueRef.current = cue

  // 焦点框跟着当前控件走（页面滚动、动画时也跟着）。
  useEffect(() => {
    if (!active) { setRing(null); return }
    let frame = 0
    const follow = () => {
      const element = document.activeElement
      setRing(element && element !== document.body ? element.getBoundingClientRect() : null)
      setKind(kindOf(element))
      frame = requestAnimationFrame(follow)
    }
    follow(); return () => cancelAnimationFrame(frame)
  }, [active])

  useEffect(() => {
    document.body.classList.toggle('pad-mode', active)
    const mouse = () => setActive(false)
    const focus = (element: HTMLElement) => { element.focus({ preventScroll: true }); element.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'smooth' }) }
    const press = (button: PadButton, event: KeyboardEvent) => {
      const say = cueRef.current
      const current = document.activeElement instanceof HTMLElement && document.activeElement !== document.body ? document.activeElement : null
      // Radix 的菜单自己处理方向键和回车。
      if (current?.closest('[role="menu"], [role="listbox"]')) return false
      if (!active) { setActive(true); if (current) return true }
      if ((button === 'left' || button === 'right') && current && kindOf(current) === 'number') {
        if (nudge(current as HTMLInputElement, button === 'left' ? -1 : 1)) say('咔', button === 'left' ? -0.3 : 0.3)
        return true
      }
      // 规范 3.1：在页签上左右移动，焦点到哪页就打开哪页。
      if ((button === 'left' || button === 'right') && current && kindOf(current) === 'tab') {
        const list = tabs(), next = list[list.indexOf(current) + (button === 'left' ? -1 : 1)]
        if (!next) { say('碰壁', button === 'left' ? -0.6 : 0.6); return true }
        next.click(); focus(next); say('切页签', button === 'left' ? -0.6 : 0.6); return true
      }
      if (button === 'up' || button === 'down' || button === 'left' || button === 'right') {
        const list = candidates(current).filter(element => element !== current).map(element => ({ element, box: element.getBoundingClientRect() }))
        const next = current ? nearest(current.getBoundingClientRect(), button, list) : (tabs().find(tab => tab.getAttribute('aria-selected') === 'true') ?? list[0]?.element)
        if (next) { focus(next); say('轻敲', panOf(next)) } else say('碰壁', button === 'left' ? -0.6 : button === 'right' ? 0.6 : 0)
        return true
      }
      if (button === 'confirm') {
        if (!current) return true
        if (kindOf(current) === 'stage') { const first = candidates(current.querySelector<HTMLElement>(focusable)).at(0); if (first) { focus(first); say('进入', panOf(first)) } return true }
        if (kindOf(current) === 'select') { say('展开', panOf(current)); (current as HTMLSelectElement).showPicker?.(); return true }
        if (kindOf(current) === 'text') { say('确认', panOf(current)); return false }   // 真机：开始语音输入
        say('确认', panOf(current)); current.click(); return true
      }
      if (button === 'r2') {
        if (current && kindOf(current) === 'select') { say('扳机拉弓 → 咔，展开', panOf(current)); (current as HTMLSelectElement).showPicker?.() }
        return true
      }
      // 规范 4.2：△ 是这一页的主操作（有草稿时「应用」），Options 是更多操作（样稿里还没有菜单）。
      if (button === 'primary') {
        const apply = [...document.querySelectorAll<HTMLButtonElement>('.top-bar button')].find(item => item.textContent?.trim() === '应用')
        if (apply && !apply.disabled) { apply.click(); say('确认 · 应用') } else say('拒绝 · 没有要应用的')
        return true
      }
      if (button === 'options') { say('拒绝 · 这里没有更多操作'); return true }
      if (button === 'back') {
        if (document.querySelector('dialog[open]')) { say('返回'); return false }   // 交给弹窗自己的 Esc
        const stage = stageOf(current)
        if (stage && stage !== current) { focus(stage); say('退出手柄图', panOf(stage)); return true }
        const selected = tabs().find(tab => tab.getAttribute('aria-selected') === 'true')
        if (selected && current !== selected) { focus(selected); say('返回', panOf(selected)) } else say('碰壁')
        return true
      }
      if (button === 'l1' || button === 'r1' || button === 'ps') {
        if (event.target instanceof HTMLElement && kindOf(event.target) === 'text') return false
        const list = tabs(), at = list.findIndex(tab => tab.getAttribute('aria-selected') === 'true')
        const next = button === 'ps' ? list[0] : list[at + (button === 'l1' ? -1 : 1)]
        if (!next) { say('碰壁', button === 'l1' ? -0.6 : 0.6); return true }
        next.click(); requestAnimationFrame(() => focus(next)); say(button === 'ps' ? '回到第一页' : '切页签', button === 'l1' ? -0.6 : 0.6)
        return true
      }
      return false
    }
    const key = (event: KeyboardEvent) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return
      const target = event.target as HTMLElement
      const typing = kindOf(target) === 'text' && target === document.activeElement
      const name = event.key.length === 1 ? event.key.toLowerCase() : event.key
      const button = keyboard[name]
      if (!button || (typing && event.key.length === 1)) return     // 输入框里照常打字
      if (press(button, event)) { event.preventDefault(); event.stopPropagation() }
    }
    window.addEventListener('keydown', key, true)
    window.addEventListener('mousemove', mouse, { passive: true })
    return () => { window.removeEventListener('keydown', key, true); window.removeEventListener('mousemove', mouse) }
  }, [active])

  return <>
    {/* 打开的 <dialog> 在最顶层，焦点框要放进它里面才看得见。 */}
    {ring && createPortal(<div className="pad-ring" style={{ top: ring.top - 4, left: ring.left - 4, width: ring.width + 8, height: ring.height + 8 }} />,
      [...document.querySelectorAll('dialog[open]')].at(-1) ?? document.body)}
    <div className="pad-cues">{cues.map(item => <span key={item.id}><small>音圈</small>{item.name}{item.pan ? <small>{item.pan < 0 ? ` 偏左 ${-item.pan}` : ` 偏右 ${item.pan}`}</small> : null}</span>)}</div>
    <footer className="pad-hints" data-active={active}>
      <span className="pad-hints-mode">{active ? '手柄' : '鼠标和键盘'}</span>
      <span className="pad-hints-spacer" />
      {hintsFor[kind].map(([button, label]) => <span key={button + label} className="pad-hint"><Glyph button={button} />{label}</span>)}
    </footer>
  </>
}

function Glyph({ button }: { button: string }) {
  const text: Record<string, string> = { confirm: '✕', back: '○', lr: 'L1 R1', 'lr-pad': '← →', r2: 'R2', dpad: '方向' }
  return <span className={`pad-glyph ${button === 'confirm' || button === 'back' ? 'pad-glyph-round' : ''}`}>{text[button]}</span>
}
