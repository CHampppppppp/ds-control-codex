import { t } from '../i18n'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { closestTo, nearest, panAt, type Box } from './geometry'
import { PadEngine, type PadHost } from './engine'
import { padEvent } from '../bridge'
import { place } from './testLayout'
import type { PadCue } from './protocol'

const box = (left: number, top: number, width = 100, height = 30): Box => ({ left, top, width, height })

describe('nearest：按位置找下一个（规范 5.2）', () => {
  //   a  b  c
  //   d     e
  //      f
  const grid = { a: box(0, 0), b: box(150, 0), c: box(300, 0), d: box(0, 60), e: box(300, 60), f: box(150, 120) }
  const list = Object.entries(grid).map(([item, value]) => ({ item, box: value }))
  const from = (name: keyof typeof grid) => list.filter(entry => entry.item !== name)
  it.each([
    ['a', 'right', 'b'], ['b', 'right', 'c'], ['c', 'right', null], ['a', 'left', null],
    ['a', 'down', 'd'], ['d', 'down', 'f'], ['f', 'up', 'b'], ['b', 'down', 'f'], ['c', 'down', 'e'],
    ['e', 'left', 'd'], ['d', 'up', 'a'], ['a', 'up', null], ['f', 'down', null],
  ] as const)('%s 往 %s → %s', (start, direction, expected) => {
    expect(nearest(grid[start], direction, from(start))).toBe(expected)
  })
  it('偏离主线的距离算三倍：宁可远一点的正下方，也不斜着跳', () => {
    const items = [{ item: 'straight', box: box(0, 200) }, { item: 'diagonal', box: box(160, 40) }]
    expect(nearest(box(0, 0), 'down', items)).toBe('straight')
    // 都是斜着的时候，偏得少的赢
    expect(nearest(box(0, 0), 'down', [{ item: 'far-off', box: box(400, 40) }, { item: 'near-off', box: box(120, 100) }])).toBe('near-off')
  })
  it('同一行错开一点点也算同一行：✕ 往左先到 □，不到斜下方的摇杆', () => {
    const cross = box(610, 363, 40, 41)
    expect(nearest(cross, 'left', [{ item: 'square', box: box(570, 323, 37, 38) }, { item: 'stick', box: box(584, 400, 12, 41) }])).toBe('square')
  })
  it('和当前控件重叠一大半的不算在那一边', () => {
    expect(nearest(box(0, 0, 100, 100), 'down', [{ item: 'overlap', box: box(0, 10, 100, 100) }])).toBeNull()
  })
  it('叠在大块上面的小控件（3D 手柄左上角的「手柄外观」）和大块之间上下走得到', () => {
    const stage = box(0, 0, 800, 400), palette = box(10, 10, 120, 30)
    expect(nearest(palette, 'down', [{ item: 'stage', box: stage }, { item: 'below', box: box(0, 420) }])).toBe('stage')
    expect(nearest(stage, 'up', [{ item: 'palette', box: palette }])).toBe('palette')
    expect(nearest(stage, 'down', [{ item: 'palette', box: palette }])).toBeNull()
  })
  it('只问排第一的那个（pad-speed）：结果和先筛掉不收的再找一样，同分时也一样', () => {
    // a 2×3 grid with ties, every subset refused: the lazy pick equals filter-then-pick
    const cells = [box(0, 100), box(150, 100), box(300, 100), box(0, 200), box(150, 200), box(300, 200), box(150, 100)]
    const items = cells.map((value, index) => ({ item: index, box: value }))
    for (let refused = 0; refused < 1 << items.length; refused++) {
      const accept = (item: number) => !(refused & (1 << item))
      const asked: number[] = []
      for (const direction of ['up', 'down', 'left', 'right'] as const) {
        const lazy = nearest(box(150, 0), direction, items, item => { asked.push(item); return accept(item) })
        expect(lazy).toBe(nearest(box(150, 0), direction, items.filter(({ item }) => accept(item))))
      }
      expect(closestTo(160, 210, items, accept)).toBe(closestTo(160, 210, items.filter(({ item }) => accept(item))))
      expect(asked.filter(accept).length).toBeLessThanOrEqual(4)   // asked once per accepted answer at most
    }
  })
  it('离一个点最近的、声像', () => {
    expect(closestTo(0, 0, [{ item: 'far', box: box(500, 500) }, { item: 'near', box: box(10, 10) }])).toBe('near')
    expect(panAt(box(0, 0, 0, 10), 1000)).toBe(-1)
    expect(panAt(box(450, 0, 100, 10), 1000)).toBe(0)
    expect(panAt(box(900, 0, 100, 10), 1000)).toBe(0.9)
  })
})

describe('协议消息（规范 7.1）', () => {
  it.each([
    [{ version: 1, type: 'pad', payload: { key: 'confirm', repeat: false } }, 'pad'],
    [{ version: 1, type: 'padMode', payload: { active: true, surface: 'window', swapConfirm: true } }, 'padMode'],
    [{ version: 1, type: 'padScroll', payload: { dx: 0, dy: 12 } }, 'padScroll'],
    [{ version: 1, type: 'pad', payload: { key: 'jump', repeat: false } }, null],
    [{ version: 1, type: 'padMode', payload: { active: true, surface: 'elsewhere', swapConfirm: false } }, null],
    [{ version: 1, id: 'ui-1', ok: true, result: {} }, null],
    [{ version: 1, type: 'status', payload: {} }, null],
  ])('%j → %s', (message, type) => { expect(padEvent(message as Record<string, unknown>)?.type ?? null).toBe(type) })
})

// ---------- 引擎：在真 DOM 上，用固定的位置 ----------

function host() {
  const cues: [PadCue, number][] = [], kinds: string[] = [], texts: string[] = []
  let undo: (() => void) | null = null
  const value: PadHost & { cues: typeof cues; kinds: string[]; texts: string[]; offerUndo: (run: () => void) => void } = {
    cues, kinds, texts,
    cue: (cue, pan) => { cues.push([cue, pan]) },
    focusKind: kind => { kinds.push(kind) },
    undo: () => { if (!undo) return false; const run = undo; undo = null; run(); return true },
    offerUndo: run => { undo = run },
    changed: () => undefined,
  }
  return value
}
const last = (h: ReturnType<typeof host>) => h.cues.at(-1)?.[0]

function mount(html: string) {
  document.body.innerHTML = html
  return (id: string) => document.getElementById(id) as HTMLElement
}

describe('焦点引擎（规范第 5 节）', () => {
  let h: ReturnType<typeof host>, engine: PadEngine
  beforeEach(() => { h = host(); engine = new PadEngine(h) })
  afterEach(() => { document.body.innerHTML = '' })

  it('第一下只让焦点框出来，之后按位置移动；到边碰壁、不绕回；连发撞墙只播一次', () => {
    const $ = mount('<button id="a">a</button><button id="b">b</button><button id="c">c</button>')
    place($('a'), 0, 0); place($('b'), 150, 0); place($('c'), 300, 0)
    $('a').focus()
    engine.handle('right'); expect(document.activeElement).toBe($('a')); expect(engine.visible).toBe(true)
    engine.handle('right'); expect(document.activeElement).toBe($('b')); expect(last(h)).toBe('select')
    engine.handle('right'); engine.handle('right'); expect(document.activeElement).toBe($('c')); expect(h.cues.at(-1)).toEqual(['wall', 0.6])
    const walls = () => h.cues.filter(([cue]) => cue === 'wall').length
    const before = walls()
    engine.handle('right', { repeat: true }); engine.handle('right', { repeat: true }); engine.handle('right', { repeat: true })
    expect(walls()).toBe(before + 1)
    engine.handle('left'); expect(document.activeElement).toBe($('b'))
  })

  it('3D 手柄这类分组对外算一站：✕ 进去落在当前选中的部位，○ 出来（3.3、5.3）', () => {
    const $ = mount('<button id="above">上</button><div id="stage" data-pad-group><button id="p1">L1</button><button id="p2" data-pad-current>R1</button></div><button id="below">下</button>')
    place($('above'), 0, 0); place($('stage'), 0, 50, 400, 300); place($('p1'), 10, 60, 40, 20); place($('p2'), 300, 60, 40, 20); place($('below'), 0, 400)
    $('above').focus(); engine.visible = true
    engine.handle('down'); expect(document.activeElement).toBe($('stage'))
    engine.handle('down'); expect(document.activeElement).toBe($('below'))
    engine.handle('up'); engine.handle('confirm'); expect(document.activeElement).toBe($('p2')); expect(last(h)).toBe('open')
    engine.handle('left'); expect(document.activeElement).toBe($('p1'))
    engine.handle('down'); expect(document.activeElement).toBe($('p1')); expect(last(h)).toBe('wall')   // 在图里走不出去
    engine.handle('back'); expect(document.activeElement).toBe($('stage')); expect(last(h)).toBe('close')
  })

  it('收起的 <details> 里面的控件不停，只停它的 summary', () => {
    const $ = mount('<details id="d"><summary id="s">手柄外观</summary><button id="inside">经典白</button></details><button id="below">下</button>')
    place($('s'), 0, 0); place($('inside'), 0, 40); place($('below'), 0, 80)
    $('s').focus(); engine.visible = true
    engine.handle('down'); expect(document.activeElement).toBe($('below'))
    ;($('d') as HTMLDetailsElement).open = true
    engine.handle('up'); expect(document.activeElement).toBe($('inside'))
  })

  it('ST-16 抽屉滑出时再次返回，只取消一次、提示一次', () => {
    const $ = mount('<dialog id="drawer" data-pad-close-cue="drawer-out"><button id="row">编辑</button></dialog>')
    const drawer = $('drawer') as HTMLDialogElement
    place(drawer, 0, 0, 300, 100); place($('row'), 0, 10)
    let cancels = 0
    drawer.addEventListener('cancel', event => { event.preventDefault(); cancels++; drawer.dataset.closing = 'true' })
    drawer.showModal(); $('row').focus(); engine.focused($('row')); engine.visible = true
    expect(engine.handle('back')).toBe(true)
    expect(engine.handle('back')).toBe(true)
    expect(h.cues.map(([cue]) => cue)).toEqual(['drawer-out'])
    expect(cancels).toBe(1)
  })

  it('弹窗打开时焦点锁在弹窗里；○ 等于取消；关掉后回到打开它的控件（3.11、5.4）', () => {
    const $ = mount('<button id="open">删除</button><dialog id="dialog"><button id="cancel" autofocus>取消</button><button id="ok">确定</button></dialog>')
    const dialog = $('dialog') as HTMLDialogElement
    place($('open'), 0, 0); place($('cancel'), 0, 100); place($('ok'), 150, 100); place(dialog, 0, 90, 300, 60)
    $('open').focus(); engine.focused($('open')); engine.visible = true
    let cancelled = 0
    dialog.addEventListener('cancel', event => { event.preventDefault(); cancelled++; dialog.close(); engine.dialogClosed() })
    dialog.showModal(); $('open').focus()
    engine.handle('right'); expect(document.activeElement).toBe($('cancel'))
    engine.handle('right'); expect(document.activeElement).toBe($('ok'))
    engine.handle('up'); expect(document.activeElement).toBe($('ok')); expect(last(h)).toBe('wall')   // 外面的按钮走不到
    expect(engine.handle('nextTab')).toBe(true); expect(last(h)).toBe('deny')
    engine.handle('back'); expect(cancelled).toBe(1); expect(last(h)).toBe('close')
    expect(document.activeElement).toBe($('open'))
  })

  it('抽屉里的行开了确认框，确认框关了回到那一行，不回到抽屉后面打开抽屉的按钮（TASTE-905）', () => {
    const $ = mount('<button id="open">全部组合</button><dialog id="drawer"><button id="row">组合 1</button></dialog><dialog id="confirm"><button id="cancel">取消</button></dialog>')
    const drawer = $('drawer') as HTMLDialogElement, confirm = $('confirm') as HTMLDialogElement
    $('open').focus(); engine.focused($('open'))
    drawer.showModal(); $('row').focus(); engine.focused($('row'))
    confirm.showModal(); $('cancel').focus(); engine.focused($('cancel'))
    confirm.close(); ;(document.activeElement as HTMLElement | null)?.blur()   // the page took the confirm away; nothing has the focus
    engine.dialogClosed()
    expect(document.activeElement).toBe($('row'))
    drawer.close(); engine.dialogClosed()
    expect(document.activeElement).toBe($('open'))
  })

  it('返回一次只退一层：输入中 → 留在这个框 → 回到小分页条 → 回到页签 → 碰壁（UNIFY）', () => {
    const $ = mount(`<div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="true">键位</button><button role="tab" id="t2" aria-selected="false">宏</button></div>
      <div data-pad-page="键位"><div data-pad-sections role="tablist"><button role="tab" id="s1" aria-selected="true">手柄</button><button role="tab" id="s2" aria-selected="false">组合键</button></div>
      <div data-pad-section="手柄"><input id="search" aria-label="搜索"><div data-pad-list><button id="row1">行 1</button><input id="name" aria-label="名字"></div></div></div>`)
    place($('t1'), 0, 0, 60); place($('t2'), 80, 0, 60); place($('s1'), 0, 30, 60); place($('s2'), 80, 30, 60); place($('search'), 0, 60); place($('row1'), 0, 100); place($('name'), 0, 150)
    $('name').focus(); engine.visible = true
    engine.handle('confirm'); expect(engine.typing).toBe($('name')); expect(last(h)).toBe('focus')
    engine.handle('back'); expect(engine.typing).toBeNull(); expect(document.activeElement).toBe($('name'))
    engine.handle('back'); expect(document.activeElement).toBe($('s1'))   // 不跳到列表顶部，也不直接回顶上页签
    engine.handle('back'); expect(document.activeElement).toBe($('t1'))
    engine.handle('back'); expect(last(h)).toBe('wall')
  })
  it('ST-01 时间表：详情在清单前面（板在左），○ 从详情照样回到清单里开着的那一行，不回清单第一行', () => {
    const $ = mount(`<div data-pad-page="提醒"><div data-layout="list-detail" data-prototype="timetable">
      <div data-pad-list><button id="r1">15:30</button><button id="r2" aria-current="true">16:00</button><button id="r3">17:30</button></div>
      <div data-pad-detail><button id="act">关闭规则</button></div></div></div>`)
    // The detail stands left of the list (the DOM keeps the list first, as ListDetail renders it).
    place($('act'), 0, 300); place($('r1'), 600, 100); place($('r2'), 600, 160); place($('r3'), 600, 220)
    $('act').focus(); engine.focused($('act')); engine.visible = true
    engine.handle('back'); expect(document.activeElement).toBe($('r2')); expect(last(h)).toBe('select')
  })
  it('清单里按 ←：先去旁边的详情，哪怕顶上的页签离得更近', () => {
    const $ = mount(`<div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="true">提醒</button></div><div data-pad-page="提醒"><div data-layout="list-detail">
      <div data-pad-list><button id="r1">喝水</button></div><div data-pad-detail><button id="add">添加提醒</button></div></div></div>`)
    place($('t1'), 500, 60, 60); place($('r1'), 600, 100); place($('add'), 0, 300)
    $('r1').focus(); engine.visible = true
    engine.handle('left'); expect(document.activeElement).toBe($('add'))
  })
  it('没有小分页的页：○ 从内容回到顶上页签', () => {
    const $ = mount(`<div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="true">宏</button></div><div data-pad-page="宏"><button id="row1">行 1</button><button id="row2">行 2</button></div>`)
    place($('t1'), 0, 0, 60); place($('row1'), 0, 50); place($('row2'), 0, 100)
    $('row2').focus(); engine.visible = true
    engine.handle('back'); expect(document.activeElement).toBe($('t1'))
  })

  it('L1 / R1 换页签，换回来时回到上次停的位置；两头循环，绕回去那一下是 edge；PS 回第一个页签（3.1、5.4、UNIFY）', async () => {
    const $ = mount(`<div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="true">键位</button><button role="tab" id="t2" aria-selected="false">宏</button></div>
      <div id="page" data-pad-page="键位"><button id="x">x</button><button id="y">y</button></div>`)
    const select = (tab: HTMLElement) => {
      for (const element of document.querySelectorAll('[role="tab"]')) element.setAttribute('aria-selected', String(element === tab))
      $('page').dataset.padPage = tab.textContent!
    }
    $('t1').addEventListener('click', () => select($('t1'))); $('t2').addEventListener('click', () => select($('t2')))
    place($('t1'), 0, 0, 60); place($('t2'), 80, 0, 60); place($('x'), 0, 50); place($('y'), 0, 100)
    $('y').focus(); engine.focused($('y')); engine.visible = true
    const frame = () => new Promise(resolve => requestAnimationFrame(resolve))
    engine.handle('nextTab'); await frame()
    expect($('t2').getAttribute('aria-selected')).toBe('true'); expect(h.cues.at(-1)).toEqual(['page', 0.6])
    expect(document.activeElement).toBe($('x'))   // 宏页第一次来：第一个控件
    engine.handle('nextTab'); await frame()   // 最后一页再往后：绕回第一页
    expect($('t1').getAttribute('aria-selected')).toBe('true'); expect(h.cues.at(-1)).toEqual(['edge', 0.6])
    expect(document.activeElement).toBe($('y'))   // 键位页上次停在 y
    engine.handle('prevTab'); await frame()       // 第一页再往前：绕到最后一页
    expect($('t2').getAttribute('aria-selected')).toBe('true'); expect(h.cues.at(-1)).toEqual(['edge', -0.6])
    engine.handle('home')
    expect($('t1').getAttribute('aria-selected')).toBe('true'); expect(document.activeElement).toBe($('t1'))
    // 在页签上 ← → 直接打开那一页
    engine.handle('right'); expect($('t2').getAttribute('aria-selected')).toBe('true'); expect(document.activeElement).toBe($('t2'))
    expect(h.cues.at(-1)?.[0]).toBe('page')
    // 走到头也循环；按住连发时到头停住
    engine.handle('right', { repeat: true }); expect($('t2').getAttribute('aria-selected')).toBe('true'); expect(last(h)).toBe('wall')
    engine.handle('right'); expect($('t1').getAttribute('aria-selected')).toBe('true'); expect(document.activeElement).toBe($('t1')); expect(last(h)).toBe('edge')
    engine.handle('left'); expect($('t2').getAttribute('aria-selected')).toBe('true'); expect(last(h)).toBe('edge')
  })

  it.each([
    ['顶上页签', 'data-pad-tabs', 'prevTab', 'nextTab', 'page'],
    ['小分页', 'data-pad-sections', 'prevSection', 'nextSection', 'section'],
  ] as const)('两种翻页条行为一样：%s 按一下就翻、两头循环、条是一站、← → 换页、↓ 进内容（UNIFY）', async (_name, mark, previous, next, cue) => {
    const $ = mount(`<div data-pad-page="页"><div ${mark} role="tablist"><button role="tab" id="a" aria-selected="true">甲</button><button role="tab" id="b" aria-selected="false">乙</button><button role="tab" id="c" aria-selected="false">丙</button></div>
      <button id="x">x</button></div>`)
    const tabs = [$('a'), $('b'), $('c')]
    for (const tab of tabs) tab.addEventListener('click', () => { for (const other of tabs) other.setAttribute('aria-selected', String(other === tab)) })
    const selected = () => tabs.find(tab => tab.getAttribute('aria-selected') === 'true')!.id
    place($('a'), 0, 0, 60); place($('b'), 80, 0, 60); place($('c'), 160, 0, 60); place($('x'), 0, 50)
    $('x').focus(); engine.focused($('x')); engine.visible = true
    const frame = () => new Promise(resolve => requestAnimationFrame(resolve))
    const seen: string[] = []
    for (const key of [next, next, next, previous, previous]) { engine.handle(key); await frame(); seen.push(`${selected()}:${last(h)}`) }
    expect(seen).toEqual([`b:${cue}`, `c:${cue}`, 'a:edge', 'c:edge', `b:${cue}`])
    // 只有当前那一页的页签是一站；从内容往上走到它，← → 换页并绕回，↓ 回内容
    engine.handle('up'); expect(document.activeElement).toBe($('b'))
    engine.handle('right'); await frame(); expect(document.activeElement).toBe($('c')); expect(last(h)).toBe(cue)
    engine.handle('right'); await frame(); expect(document.activeElement).toBe($('a')); expect(last(h)).toBe('edge')
    engine.handle('down'); expect(document.activeElement).toBe($('x'))
  })

  it('拿起 / 放下 data-pad-hold 的控件时在它上面发 padhold（页面据此决定扳机上有没有效果）', () => {
    const $ = mount(`<div id="bench"><canvas id="curve" tabindex="0" data-pad-hold="lr:选点"></canvas><button id="other">别处</button></div>`)
    place($('curve'), 0, 0); place($('other'), 0, 60)
    const seen: boolean[] = []
    $('bench').addEventListener('padhold', event => seen.push((event as CustomEvent<boolean>).detail))
    $('curve').focus(); engine.focused($('curve')); engine.visible = true
    engine.handle('confirm'); expect(seen).toEqual([true])            // ✕ 拿起
    engine.handle('back'); expect(seen).toEqual([true, false])        // ○ 放下
    engine.handle('confirm'); $('other').focus(); engine.focused($('other'))
    expect(seen).toEqual([true, false, true, false])                  // 焦点走了也算放下
  })

  it('data-pad-triggers="feel"：曲线拿起来时 L2 / R2 安静地不翻小分页，○ 放下后照常翻（CFG-TRIGGER）', () => {
    const $ = mount(`<div data-pad-page="工坊"><div data-pad-sections role="tablist"><button role="tab" id="s1" aria-selected="true">扳机</button><button role="tab" id="s2" aria-selected="false">音圈</button></div>
      <div data-pad-triggers="feel"><canvas id="curve" tabindex="0" data-pad-hold="lr:选点"></canvas></div></div>`)
    let clicks = 0
    $('s2').addEventListener('click', () => { clicks++ })
    place($('s1'), 0, 0, 60); place($('s2'), 80, 0, 60); place($('curve'), 0, 60)
    $('curve').focus(); engine.focused($('curve')); engine.visible = true
    engine.handle('confirm')   // 拿起曲线
    const before = h.cues.length
    engine.handle('nextSection')
    expect(clicks).toBe(0); expect(h.cues.length).toBe(before)
    engine.handle('back')      // 放下曲线：焦点还在曲线上，L2 / R2 照常翻
    engine.handle('nextSection')
    expect(clicks).toBe(1)
  })

  it('data-pad-triggers-taken="r2"：实验室里实验自己占着 R2 时，手柄的 R2 安静地不翻小分页；L2 和键盘的 ] 照常翻（B7）', () => {
    const $ = mount(`<div data-pad-page="实验室"><div aria-label="Lab" data-pad-triggers-taken="r2"><div data-pad-sections role="tablist"><button role="tab" id="s1" aria-selected="false">掷骰子</button><button role="tab" id="s2" aria-selected="true">空中作画</button><button role="tab" id="s3" aria-selected="false">手感确认</button></div>
      <button id="clear">清空</button></div></div>`)
    const clicks: string[] = []
    for (const id of ['s1', 's2', 's3']) $(id).addEventListener('click', () => clicks.push(id))
    place($('s1'), 0, 0, 60); place($('s2'), 80, 0, 60); place($('s3'), 160, 0, 60); place($('clear'), 0, 60)
    $('clear').focus(); engine.focused($('clear')); engine.visible = true
    const before = h.cues.length
    expect(engine.handle('nextSection', { source: 'pad' })).toBe(true)
    expect(clicks).toEqual([]); expect(h.cues.length).toBe(before)
    engine.handle('nextSection', { source: 'keyboard' })
    expect(clicks).toEqual(['s3'])
    engine.handle('prevSection', { source: 'pad' })
    expect(clicks).toEqual(['s3', 's1'])
  })

  it('连发比平滑滚动快：刚走到窗口下面的控件，下一下 ↓ 接着往下，不跳回屏幕上的（TASTE-905）；右摇杆滚走的才回到屏幕上（5.6）', () => {
    const $ = mount('<button id="a">a</button><button id="b">b</button><button id="c">c</button>')
    place($('a'), 0, 600); place($('b'), 0, 900); place($('c'), 0, 1000)   // jsdom does not scroll: b and c stay below the window
    $('a').focus(); engine.focused($('a')); engine.visible = true
    engine.handle('down'); expect(document.activeElement).toBe($('b'))
    engine.handle('down'); expect(document.activeElement).toBe($('c'))
    engine.scroll(0, 120)   // the right stick: c now counts as scrolled away
    engine.handle('up'); expect(document.activeElement).toBe($('a'))   // the nearest control on screen
  })

  it('会滚的一栏：没滚出来的几行排在钉住的按钮前面；从外面走不到藏在边后面的行（UI-0.6.1）', () => {
    const $ = mount(`<button id="new">新建</button><button id="bin">回收站</button><div id="pane" style="overflow-y: auto">${Array.from({ length: 6 }, (_, i) => `<button id="r${i}">${i}</button>`).join('')}
      <div id="foot" style="position: sticky"><button id="done">完成</button></div></div>`)
    // Rows 2 and 3 show; 0 and 1 are behind the toolbar above the pane, 4 is behind the foot and 5 below the pane.
    place($('new'), 0, 60, 80, 40); place($('bin'), 100, 60, 80, 40); place($('pane'), 0, 100, 300, 200)
    for (let i = 0; i < 6; i++) place($(`r${i}`), 0, 20 + i * 50, 300, 40)
    place($('foot'), 0, 240, 300, 60); place($('done'), 0, 250, 80, 40)
    Object.defineProperty($('pane'), 'scrollHeight', { configurable: true, value: 400 })
    Object.defineProperty($('pane'), 'clientHeight', { configurable: true, value: 200 })
    const walk = (from: string, ...keys: ('up' | 'down' | 'left' | 'right')[]) => { $(from).focus(); engine.focused($(from)); engine.visible = true; return keys.map(key => { engine.handle(key); return document.activeElement?.id }) }
    expect(walk('r3', 'down', 'down', 'down')).toEqual(['r4', 'r5', 'r5'])   // jsdom does not scroll: the foot stays above the last row
    expect(walk('r2', 'up', 'up')).toEqual(['r1', 'r0'])
    expect(walk('new', 'right')).toEqual(['bin'])
    expect(walk('new', 'down')).toEqual(['r2'])
  })

  it('展开的列表被右摇杆滚走后，焦点跟着留在列表看得见的地方，↓ 不会把列表拽回去', () => {
    const $ = mount(`<div id="list" role="listbox" data-pad-menu style="overflow-y: auto">${Array.from({ length: 20 }, (_, i) => `<button role="option" id="o${i}">${i}</button>`).join('')}</div>`)
    const list = $('list')
    let top = 0
    const lay = () => { for (let i = 0; i < 20; i++) place($(`o${i}`), 0, 100 + i * 30 - top, 200, 30) }
    place(list, 0, 100, 200, 150); lay()
    Object.defineProperty(list, 'scrollHeight', { configurable: true, value: 600 })
    Object.defineProperty(list, 'clientHeight', { configurable: true, value: 150 })
    Object.defineProperty(list, 'scrollTop', { configurable: true, get: () => top, set: (v: number) => { top = v } })
    list.scrollBy = ((options: ScrollToOptions) => { top += options.top ?? 0; lay() }) as typeof list.scrollBy
    $('o0').focus(); engine.focused($('o0')); engine.visible = true
    engine.scroll(0, 300)   // 滚过 10 个
    expect(document.activeElement).toBe($('o10'))   // 看得见的第一个
    engine.handle('down'); expect(document.activeElement).toBe($('o11')); expect(top).toBe(300)
    engine.scroll(0, -300)
    expect(document.activeElement).toBe($('o4'))     // 往回滚：看得见的最后一个
  })

  it('右摇杆先滚焦点所在的装不下的输入框，到头再推一次才滚外面', () => {
    vi.useFakeTimers()
    const $ = mount('<div id="log" data-pad-scroll></div><textarea id="box" style="overflow-y: auto"></textarea>')
    const tall = (element: HTMLElement) => {
      let top = 0
      Object.defineProperty(element, 'scrollHeight', { configurable: true, value: 200 })
      Object.defineProperty(element, 'clientHeight', { configurable: true, value: 100 })
      Object.defineProperty(element, 'scrollTop', { configurable: true, get: () => top, set: (v: number) => { top = Math.max(0, Math.min(100, v)) } })
      element.scrollBy = ((options: ScrollToOptions) => { element.scrollTop += options.top ?? 0 }) as typeof element.scrollBy
    }
    const box = $('box'), log = $('log')
    tall(box); tall(log); place(box, 0, 100)
    box.focus(); engine.focused(box); engine.visible = true
    const at = () => [box.scrollTop, log.scrollTop]
    for (let i = 0; i < 5; i++) { engine.scroll(0, 40); vi.advanceTimersByTime(16) }
    expect(at()).toEqual([100, 0])    // 同一次推：停在输入框的底
    vi.advanceTimersByTime(300); engine.scroll(0, 40)
    expect(at()).toEqual([100, 40])   // 再推一次：对话
    engine.scroll(0, -30)
    expect(at()).toEqual([70, 40])    // 往回：又是输入框
    vi.useRealTimers()
  })

  it('data-pad-hold：✕ 拿起后按键转给它（方向 / Enter / Escape / + / Delete、右摇杆 padscroll），它不要的 ✕ / ○ 是放下（CFG-TRIGGER）', () => {
    const $ = mount('<div id="curve" tabindex="0" data-pad-hold="lr:选点,confirm:抓住,primary:加点">curve</div><button id="below">below</button>')
    place($('curve'), 0, 0, 300, 100); place($('below'), 0, 140)
    const keys: string[] = []
    let grab = false
    $('curve').addEventListener('keydown', (e) => {
      keys.push(e.key)
      if (e.key === 'Enter' && !grab) { grab = true; e.preventDefault() }       // 第一下 ✕ 抓住点；第二下不要 → 放下曲线
      if (e.key.startsWith('Arrow') || e.key === '+') e.preventDefault()
    })
    const drags: unknown[] = []
    $('curve').addEventListener('padscroll', (e) => { drags.push((e as CustomEvent).detail); e.preventDefault() })
    $('curve').focus(); engine.focused($('curve')); engine.visible = true
    engine.handle('confirm'); expect(last(h)).toBe('open'); expect(engine.view().held).toBe(true)
    expect(engine.view().hints).toEqual([['lr', '选点'], ['confirm', '抓住'], ['primary', '加点']])
    engine.handle('down'); engine.handle('right'); engine.handle('confirm'); engine.handle('primary')
    engine.scroll(3, -4)
    expect(keys).toEqual(['ArrowDown', 'ArrowRight', 'Enter', '+']); expect(drags).toEqual([{ dx: 3, dy: -4 }])
    expect(document.activeElement).toBe($('curve')); expect(engine.view().held).toBe(true)
    engine.handle('options'); expect(last(h)).toBe('deny')   // 它没要 Delete
    engine.handle('confirm'); expect(last(h)).toBe('close'); expect(engine.view().held).toBe(false)
    engine.handle('down'); expect(document.activeElement).toBe($('below'))
    $('curve').focus(); engine.focused($('curve')); engine.handle('confirm'); engine.handle('back')
    expect(engine.view().held).toBe(false)   // ○ 没人要：放下
  })

  it('数字框指着时 ← → 不改值；✕ 拿起来后加减一格，到范围边上碰壁；每格 detent 带声像（第二版）', () => {
    const $ = mount('<input id="n" inputmode="decimal" data-pad-step="100" data-pad-min="100" data-pad-max="300">')
    const input = $('n') as HTMLInputElement
    input.value = '200'; place(input, 0, 0)
    const values: string[] = []
    input.addEventListener('input', () => values.push(input.value))
    input.focus(); engine.visible = true
    engine.handle('right'); expect(input.value).toBe('200'); expect(last(h)).toBe('wall')
    engine.handle('confirm'); expect(last(h)).toBe('open')
    engine.handle('right'); expect(input.value).toBe('300'); expect(h.cues.at(-1)).toEqual(['detent', 0.3])
    engine.handle('right'); expect(input.value).toBe('300'); expect(h.cues.at(-1)).toEqual(['wall', 0.6])
    engine.handle('left'); engine.handle('left'); expect(input.value).toBe('100'); expect(h.cues.at(-1)).toEqual(['detent', -0.3])
    engine.handle('left'); expect(h.cues.at(-1)).toEqual(['wall', -0.6])
    expect(values).toEqual(['300', '200', '100'])
    engine.handle('confirm'); expect(last(h)).toBe('close')   // 放下：值留着
    engine.handle('left'); expect(input.value).toBe('100')
    engine.handle('confirm'); engine.handle('right'); engine.handle('right'); expect(input.value).toBe('300')
    engine.handle('back'); expect(input.value).toBe('100'); expect(last(h)).toBe('close')   // ○：回到拿起前
    engine.handle('right'); expect(input.value).toBe('100')
  })

  it('分段选择 ← → 在段之间走，旁边没有东西就碰壁；✕ 选中（3.6）', () => {
    const $ = mount('<div id="row" data-pad-segments><button id="s1">鼠标功能</button><button id="s2">键盘功能</button></div><button id="below">下一行更靠右的</button>')
    place($('row'), 0, 0, 210); place($('s1'), 0, 0); place($('s2'), 110, 0); place($('below'), 300, 60)
    let picked = ''
    $('s2').addEventListener('click', () => { picked = 's2' })
    $('s1').focus(); engine.visible = true
    engine.handle('right'); expect(document.activeElement).toBe($('s2'))
    engine.handle('right'); expect(document.activeElement).toBe($('s2')); expect(last(h)).toBe('wall')
    engine.handle('confirm'); expect(picked).toBe('s2'); expect(last(h)).toBe('activate')
  })

  it('分段到头再按，走到同一行旁边的东西，回来也行；按住连发时到头停住（MP-01：标签行和回形针）', () => {
    const $ = mount('<div id="row" data-pad-segments><button id="s1">想法</button><button id="s2">新标签</button></div><button id="clip">附件</button>')
    place($('row'), 0, 0, 210); place($('s1'), 0, 0); place($('s2'), 110, 0); place($('clip'), 300, 0)
    $('s2').focus(); engine.visible = true
    engine.handle('right', { repeat: true }); expect(document.activeElement).toBe($('s2')); expect(last(h)).toBe('wall')
    engine.handle('right'); expect(document.activeElement).toBe($('clip')); expect(last(h)).toBe('select')
    engine.handle('left'); expect(document.activeElement).toBe($('s2'))
    engine.handle('left'); expect(document.activeElement).toBe($('s1'))
  })

  it('两栏的抽屉：左边一栏里的分段到头再按，走到右边那一栏（UI-0.6.1）', () => {
    const $ = mount('<div id="card"><div id="row" data-pad-segments><button id="s1">松开</button><button id="s2">点按</button></div><div id="low" data-pad-segments><button id="t1">四个更长的</button></div></div><button id="far">光标处</button>')
    place($('card'), 0, 0, 400, 200); place($('row'), 100, 0, 210); place($('s1'), 100, 0); place($('s2'), 210, 0); place($('low'), 100, 60, 250); place($('t1'), 100, 60, 250); place($('far'), 500, 90)
    $('s2').focus(); engine.visible = true
    engine.handle('right'); expect(document.activeElement).toBe($('far'))
  })

  it('下拉框：✕ 展开（第二版不再有 R2 展开）；焦点种类告诉 Swift（3.7、7.2）', () => {
    const $ = mount('<button id="s" role="combobox" aria-haspopup="listbox">a</button><button id="b">b</button>')
    let opened = 0
    $('s').addEventListener('click', () => { opened += 1 })
    place($('s'), 0, 0); place($('b'), 0, 50)
    $('b').focus(); engine.visible = true
    engine.handle('up'); expect(h.kinds.at(-1)).toBe('select')
    engine.handle('confirm'); expect(opened).toBe(1); expect(last(h)).toBe('open')
    engine.handle('down'); expect(h.kinds.at(-1)).toBe('other')
  })

  it('停用的控件也能停（读原因），✕ 播拒绝；△ 先撤销，再按主操作；没有就拒绝（3、3.14、4.2）', () => {
    const $ = mount('<button id="a">a</button><button id="off" disabled data-pad-reason="没有草稿">应用</button><button id="go" data-pad-primary>保存</button>')
    place($('a'), 0, 0); place($('off'), 150, 0); place($('go'), 0, 100)
    let saved = 0, undone = 0
    $('go').addEventListener('click', () => saved++)
    $('a').focus(); engine.visible = true
    engine.handle('right'); expect(engine.current()).toBe($('off')); expect(engine.view().reason).toBe('没有草稿')
    engine.handle('confirm'); expect(last(h)).toBe('deny')
    h.offerUndo(() => undone++)
    engine.handle('primary'); expect(undone).toBe(1); expect(saved).toBe(0); expect(last(h)).toBe('close')
    engine.handle('primary'); expect(saved).toBe(1); expect(last(h)).toBe('activate')
    $('go').setAttribute('disabled', ''); engine.handle('primary'); expect(last(h)).toBe('deny')
  })

  it('TASTE-207：页面没有主操作时 △ 应用底栏的草稿；页面有主操作、草稿不归 △ 或正在应用时不碰它', () => {
    const $ = mount('<button id="a">a</button>')
    place($('a'), 0, 0)
    let applied = 0, draft = { primary: true, busy: false }
    h.draft = () => { if (!draft.primary || draft.busy) return false; applied++; return true }
    $('a').focus(); engine.visible = true
    engine.handle('primary'); expect(applied).toBe(1); expect(last(h)).toBe('activate')
    draft = { primary: true, busy: true }; engine.handle('primary'); expect(applied).toBe(1); expect(last(h)).toBe('deny')
    draft = { primary: false, busy: false }; engine.handle('primary'); expect(applied).toBe(1); expect(last(h)).toBe('deny')
    draft = { primary: true, busy: false }
    const go = document.createElement('button'); go.dataset.padPrimary = ''; document.body.append(go); place(go, 0, 100)
    let saved = 0; go.addEventListener('click', () => saved++)
    engine.handle('primary'); expect(saved).toBe(1); expect(applied).toBe(1)
  })

  it('TASTE-207：拿起来的扳机曲线，底栏多一条 L2 R2 试手感', () => {
    const $ = mount('<div data-pad-triggers="feel"><canvas id="c" tabindex="0" data-pad-hold="lr:选点,confirm:抓住"></canvas></div><button id="b">b</button>')
    place($('c'), 0, 0); place($('b'), 0, 100)
    $('c').focus(); engine.visible = true
    engine.handle('confirm')
    expect(engine.view().hints.at(-1)).toEqual(['triggers', '试手感'])
  })

  it('输入框：键盘 ✕ 进入输入；手柄 ✕ 回到平常的映射，不开语音；没写的键播拒绝（3.13、4.6）', () => {
    const $ = mount('<input id="t" aria-label="标题"><button id="b">外面</button>')
    place($('t'), 0, 0); place($('b'), 0, 40); $('t').focus(); engine.visible = true
    engine.handle('confirm'); expect(engine.typing).toBe($('t')); expect(last(h)).toBe('focus')
    engine.handle('back'); expect(engine.typing).toBe(null)
    engine.handle('confirm', { source: 'pad' })
    expect(h.kinds.at(-1)).toBe('native'); expect(engine.typing).toBe($('t')); expect(engine.view().practice).toBe(t('pad.typing.hint'))
    engine.leaveNative(); expect(engine.typing).toBe(null); expect(h.kinds.at(-1)).toBe('text')
    engine.handle('options'); expect(last(h)).toBe('deny')
  })

  it('Options 在列表行上发 padoptions，行自己打开菜单（4.2）', () => {
    const $ = mount('<div id="row" data-pad-options><button id="r">行</button></div>')
    place($('r'), 0, 0); $('r').focus(); engine.visible = true
    $('row').addEventListener('padoptions', event => event.preventDefault())
    engine.handle('options'); expect(last(h)).toBe('open')
  })

  it('BELL-EXIT：铃铛打开的提醒中心不在页签里；○ 从里面关上它，焦点回到铃铛，播「收起」，提示条写「关闭」', () => {
    const $ = mount(`<header class="top-bar"><button id="bell" aria-pressed="true" data-pad-closes>铃铛</button></header>
      <div data-pad-tabs role="tablist"><button role="tab" id="t1" aria-selected="false">键位</button><button role="tab" id="t2" aria-selected="false">宏</button></div>
      <div id="page" data-pad-page="diagnostics"><button id="x">重新读取</button><button id="y">恢复默认</button></div>`)
    // 铃铛再按一下：回到打开它之前的那一页
    $('bell').addEventListener('click', () => { $('bell').setAttribute('aria-pressed', 'false'); $('t1').setAttribute('aria-selected', 'true'); $('page').dataset.padPage = '键位' })
    place($('bell'), 400, 0, 40); place($('t1'), 0, 50, 60); place($('t2'), 80, 50, 60); place($('x'), 0, 100); place($('y'), 0, 150)
    $('y').focus(); engine.focused($('y')); engine.visible = true
    expect(engine.view().hints.at(-1)).toEqual(['back', t('action.close.action')])
    engine.handle('back')
    expect($('bell').getAttribute('aria-pressed')).toBe('false'); expect($('t1').getAttribute('aria-selected')).toBe('true')
    expect(document.activeElement).toBe($('bell')); expect(last(h)).toBe('close')
    // 停在铃铛上也一样能关；手柄来的 ○ 和键盘的 Esc 一样
    $('bell').setAttribute('aria-pressed', 'true'); $('t1').setAttribute('aria-selected', 'false')
    engine.handle('back', { source: 'pad' }); expect(document.activeElement).toBe($('bell')); expect($('bell').getAttribute('aria-pressed')).toBe('false'); expect(last(h)).toBe('close')
  })
})
