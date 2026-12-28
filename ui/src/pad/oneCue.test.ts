// ST-15 · 一下一个提示。两种传输都只留最后一个提示（USB 是同一个 `feedback` 播放，蓝牙先
// `stopCoils`），前一个被切掉多少看传输的时序：同一下按键发两个提示，USB 和蓝牙手感不一样。所以一下只发一个：控件自己的提示
// （到达时的 detent / edge、按下时的 theme-roll / deny、开合时的 drawer-in / drawer-out）替代引擎通用的 select / activate / close / open。
// 页面什么都不说时，引擎和以前一样、同样早地播它自己的。
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { PadEngine, type PadHost } from './engine'
import { place } from './testLayout'
import type { PadCue } from './protocol'

function host() {
  const cues: PadCue[] = []
  const value: PadHost & { cues: PadCue[] } = { cues, cue: cue => { cues.push(cue) }, focusKind: () => undefined, undo: () => false, changed: () => undefined }
  return value
}
function mount(html: string) {
  document.body.innerHTML = html
  return (id: string) => document.getElementById(id) as HTMLElement
}
const frame = () => new Promise(resolve => requestAnimationFrame(() => resolve(null)))

describe('一下一个提示（ST-15）', () => {
  let h: ReturnType<typeof host>, engine: PadEngine
  /** What a block plays through `usePadCue` (the pad layer tells the engine first, as PadLayer does). */
  const blockCue = (cue: PadCue) => { engine.heard(); h.cue(cue, 0) }
  beforeEach(() => { h = host(); engine = new PadEngine(h) })
  afterEach(() => { document.body.innerHTML = '' })

  it('走到一个自己有到达提示的控件：只有它的提示，没有 select；别的控件照常 select', () => {
    const $ = mount('<button id="a">a</button><button id="theme">夜航</button><button id="c">c</button>')
    place($('a'), 0, 0); place($('theme'), 0, 60); place($('c'), 0, 120)
    $('theme').addEventListener('focus', () => blockCue('detent'))
    $('a').focus(); engine.visible = true
    engine.handle('down'); expect(document.activeElement).toBe($('theme')); expect(h.cues).toEqual(['detent'])
    engine.handle('down'); expect(document.activeElement).toBe($('c')); expect(h.cues).toEqual(['detent', 'select'])
  })

  it('按下时页面自己说了（随机一套的 theme-roll、拒绝的 deny）：没有 activate；页面不说时 activate 和以前一样立刻播', () => {
    const $ = mount('<button id="roll">随机一套</button><button id="plain">普通</button><button id="go" data-pad-primary>用这套</button>')
    place($('roll'), 0, 0); place($('plain'), 0, 60); place($('go'), 0, 120)
    $('roll').addEventListener('click', () => blockCue('theme-roll'))
    $('roll').focus(); engine.visible = true
    engine.handle('confirm'); expect(h.cues).toEqual(['theme-roll'])
    $('plain').focus()
    engine.handle('confirm'); expect(h.cues).toEqual(['theme-roll', 'activate'])   // synchronous, as before
    $('go').addEventListener('click', () => blockCue('deny'))
    engine.handle('primary'); expect(h.cues).toEqual(['theme-roll', 'activate', 'deny'])
  })

  it('页面打开弹窗时自己播了 drawer-in：下一帧不再补 open；页面不说时照常补 open', async () => {
    const $ = mount('<button id="drawer">圆键</button><button id="plain">选应用</button>')
    place($('drawer'), 0, 0); place($('plain'), 0, 60)
    const open = (cue: PadCue | null) => () => {
      const dialog = document.createElement('dialog'); dialog.setAttribute('open', ''); dialog.innerHTML = '<button>里面</button>'
      document.body.append(dialog); place(dialog, 0, 200, 300, 100); place(dialog.firstElementChild!, 0, 200)
      if (cue) queueMicrotask(() => blockCue(cue))   // a block's layout effect, in the render React runs after the click
    }
    $('drawer').addEventListener('click', open('drawer-in'))
    $('drawer').focus(); engine.visible = true
    engine.handle('confirm'); await frame()
    expect(h.cues).toEqual(['activate', 'drawer-in'])   // same task: the later one is what both transports play
    document.querySelector('dialog')!.remove(); h.cues.length = 0
    $('plain').addEventListener('click', open(null))
    $('plain').focus()
    engine.handle('confirm'); await frame()
    expect(h.cues).toEqual(['activate', 'open'])
  })

  it('弹出层（<details data-pad-toggle-cue>）：✕ 打开、○ 收起都只有它自己的 drawer-in / drawer-out', async () => {
    const $ = mount(`<details id="pop" data-pad-toggle-cue=""><summary id="head">定位步长</summary><div data-pad-escape=""><button id="fine">细调</button></div></details>`)
    place($('head'), 0, 0); place($('fine'), 0, 60)
    const pop = $('pop') as HTMLDetailsElement
    pop.addEventListener('toggle', () => blockCue(pop.open ? 'drawer-in' : 'drawer-out'))
    $('fine').addEventListener('keydown', event => { if (event.key === 'Escape') { pop.open = false; $('head').focus() } })
    $('head').focus(); engine.visible = true
    engine.handle('confirm'); expect(pop.open).toBe(true); expect(h.cues).toEqual([])
    await new Promise(resolve => setTimeout(resolve, 0)); expect(h.cues).toEqual(['drawer-in'])
    $('fine').focus()
    engine.handle('back', { source: 'pad' }); expect(pop.open).toBe(false); expect(h.cues).toEqual(['drawer-in'])
    await new Promise(resolve => setTimeout(resolve, 0)); expect(h.cues).toEqual(['drawer-in', 'drawer-out'])
  })

  it('没有标记的 <details>（收起的一段）照旧：✕ 播 activate', () => {
    const $ = mount('<details id="fold"><summary id="head">更多</summary><button>里面</button></details>')
    place($('head'), 0, 0)
    $('head').focus(); engine.visible = true
    engine.handle('confirm'); expect(($('fold') as HTMLDetailsElement).open).toBe(true); expect(h.cues).toEqual(['activate'])
  })

  it('焦点离开拿起来的编辑器（L1 翻页）：放下，padhold false，不留在拿起状态', () => {
    const $ = mount(`<div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="true">工坊</button><button role="tab" id="t2" aria-selected="false">实验室</button></div>
      <div data-pad-page="工坊"><canvas id="curve" tabindex="0" data-pad-hold="lr:选点"></canvas></div>`)
    place($('t1'), 0, 0, 60); place($('t2'), 80, 0, 60); place($('curve'), 0, 60)
    const held: boolean[] = []
    $('curve').addEventListener('padhold', event => held.push((event as CustomEvent<boolean>).detail))
    $('t2').addEventListener('click', () => { $('t1').setAttribute('aria-selected', 'false'); $('t2').setAttribute('aria-selected', 'true') })
    $('curve').focus(); engine.focused($('curve')); engine.visible = true
    engine.handle('confirm'); expect(engine.carrying).toBe($('curve'))
    engine.handle('nextTab'); expect(h.cues.at(-1)).toBe('page')
    $('t2').focus(); engine.focused($('t2'))
    expect(engine.carrying).toBeNull(); expect(held).toEqual([true, false])
  })
})
