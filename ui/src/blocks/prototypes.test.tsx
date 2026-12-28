// ST-01 · 页面原型的参数和检查：每一样都有「允许」和「拒绝」的用例（docs/ui-rules.md §页面原型）。
import { render } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import type { ReactNode } from 'react'
import { lean } from '../theme'
import { SlabProvider, useSlab, type SlabPlace } from './Slab'
import { mockFrame, restSlab, type SlabFrame } from './slabGeometry'
import { ListDetail, detailWant, listDetailSlab, listDetailSplit } from './layout'
import { OverviewFigure } from './overviewFigure'
import { SceneLayout, SlabPanel, sceneSlab } from './stage'
import { ActionRow } from './actions'
import { Button } from './buttons'
import { boardColumns, boardSlab, coversPage, noSlab, listDetailPrototype, prototypeMin, readingMeasure, readingSplit, shareRange, stageSpan, timetableSlab, timetableSplit } from './prototypes'
import { rules } from '../rules/rules'

/** The page area of the three sizes the checks use (content 960×640, 1180×780, 1728×1080, minus the bars 76 + 48). */
const sizes: Record<string, SlabFrame> = { 最小: { width: 960, height: 516 }, 默认: { width: 1180, height: 656 }, 最大: { width: 1728, height: 956 } }
type Lean = ReturnType<typeof lean>
type Place = (frame: SlabFrame, lean: Lean) => { l: number | null; r: number | null; at: number }
const leans = [-20, 0, 20].map(angle => ({ angle, k: lean(angle) }))

function Placed({ place, children }: { place: SlabPlace | null; children: ReactNode }) { useSlab(place); return <>{children}</> }
const onSlab = (place: SlabPlace | null, children: ReactNode) => render(<SlabProvider><Placed place={place}>{children}</Placed></SlabProvider>)

afterEach(() => { document.body.innerHTML = '' })

describe('整幅展示 board', () => {
  it('允许：三档窗口里两列直的标签，各在 184–360，中间给主角至少 240', () => {
    for (const [name, frame] of Object.entries(sizes)) {
      const columns = boardColumns(frame)!
      expect(columns, name).not.toBeNull()
      expect(columns.width, name).toBeGreaterThanOrEqual(prototypeMin.boardColumn)
      expect(columns.width, name).toBeLessThanOrEqual(360)
      expect(columns.figure, name).toBeGreaterThanOrEqual(prototypeMin.list)
      // Both columns inside the stage (1440 at most, centred).
      const stage = Math.min(frame.width, 1440), x0 = (frame.width - stage) / 2
      expect(columns.inner.l - columns.width, name).toBeGreaterThanOrEqual(x0 + 24)
      expect(columns.inner.r + columns.width, name).toBeLessThanOrEqual(x0 + stage - 24)
    }
  })
  it('拒绝：两列 184 加中间 240 都放不下的页面区（比最小窗口还窄）', () => {
    expect(boardColumns({ width: 700, height: 500 })).toBeNull()
  })
  it('板铺满页面：boardSlab 两头都出页面；斜度不切任何一列', () => {
    for (const { k } of leans) {
      const spec = (boardSlab() as Place)(mockFrame, k)
      expect(coversPage(spec)).toBe(true)
      expect(spec.at).toBe(mockFrame.height / 2)
    }
    expect(coversPage({ l: 300, r: null })).toBe(false)
  })
  it('允许：OverviewFigure board 站在整幅的板上，标签穿板的颜色', () => {
    const { container } = onSlab(boardSlab(), <OverviewFigure board label="键位" figure={<div />} left={[{ id: 'l2', text: 'A', glyph: null }]} right={[{ id: 'r2', text: 'B', glyph: null }]} empty="未设置" />)
    const root = container.querySelector('[data-layout="overview"]')!
    expect(root.getAttribute('data-prototype')).toBe('board')
    expect(root.hasAttribute('data-uncovered')).toBe(false)
    expect(container.querySelector('.b-keylabels')!.hasAttribute('data-board')).toBe(true)
  })
  it('拒绝：OverviewFigure board 放在有边的板上（walk.test 见到 data-uncovered 就失败）', () => {
    const { container } = onSlab(sceneSlab(), <OverviewFigure board label="键位" figure={<div />} left={[]} right={[]} empty="未设置" />)
    expect(container.querySelector('[data-layout="overview"]')!.hasAttribute('data-uncovered')).toBe(true)
  })
  it('旧用法不变：不给 board 就没有原型标记，标签照旧沿板边', () => {
    const { container } = onSlab(null, <OverviewFigure label="键位" figure={<div />} left={[]} right={[]} empty="未设置" />)
    const root = container.querySelector('[data-layout="overview"]')!
    expect(root.hasAttribute('data-prototype')).toBe(false)
    expect(root.hasAttribute('data-uncovered')).toBe(false)
  })
})

describe('不铺板 noSlab', () => {
  it('允许：三档窗口 × 斜度 −20°/0°/+20°，板的左边在整页高度上都在页面右边外面', () => {
    for (const frame of Object.values(sizes)) for (const { angle, k } of leans) {
      const spec = (noSlab as Place)(frame, k)
      for (const y of [0, frame.height / 2, frame.height]) expect(spec.l! + k.l * (spec.at - y), `${frame.width} ${angle}° y ${y}`).toBeGreaterThan(frame.width)
    }
  })
  it('拒绝（为什么不用 null）：useSlab(null) 停放的带子在右边露出来，压到铺满舞台的内容', () => {
    const frame = sizes.默认, k = lean(20), parked = restSlab(frame, k.l)
    expect(Math.min(parked.l! + k.l * parked.at, parked.l! - k.l * (frame.height - parked.at))).toBeLessThan(frame.width)
  })
})

describe('纸面阅读 reading', () => {
  it('允许：三档窗口里清单约 28%（240–400），正文至少 360，行长到 680 为止', () => {
    for (const [name, frame] of Object.entries(sizes)) {
      const split = readingSplit(frame)!
      expect(split, name).not.toBeNull()
      expect(split.list, name).toBeGreaterThanOrEqual(240)
      expect(split.list, name).toBeLessThanOrEqual(400)
      expect(split.detail, name).toBeGreaterThanOrEqual(prototypeMin.reading)
      expect(split.list + split.gap + split.detail, name).toBe(stageSpan(frame).width)
    }
    expect(readingMeasure).toBe(680)
  })
  it('拒绝：正文不到 360 时上下叠（null），不压字', () => {
    expect(readingSplit({ width: 600, height: 500 })).toBeNull()
  })
  it('允许：ListDetail detailOn="paper" 没有板，正文在纸上，底下钉一条', () => {
    const { container } = onSlab(null, <ListDetail detailOn="paper" list={<button>记录</button>} detail={<p>正文</p>} detailFoot={<button>播放</button>} />)
    const root = container.querySelector('[data-layout="list-detail"]') as HTMLElement
    expect(root.dataset.prototype).toBe('reading')
    expect(root.hasAttribute('data-panes')).toBe(true)
    expect(root.style.getPropertyValue('--b-measure')).toBe('680px')
    const detail = root.querySelector('.b-list-detail-detail')!
    expect(detail.hasAttribute('data-surface')).toBe(false)
    expect(detail.querySelector('.b-list-detail-foot')!.textContent).toBe('播放')
    expect(root.querySelector('.b-reach')).toBeNull()   // no slab edge to reach past
  })
})

describe('时间表 timetable', () => {
  it('允许：三档窗口 × 斜度 −20°/0°/+20°，板上的详情和纸上的清单都不窄于 320，中间留白加板边扫过的一段', () => {
    for (const [name, frame] of Object.entries(sizes)) for (const { angle, k } of leans) {
      const split = timetableSplit(frame, k.r)!
      expect(split, `${name} ${angle}°`).not.toBeNull()
      expect(split.rows, `${name} ${angle}°`).toBeGreaterThanOrEqual(prototypeMin.timetable)
      expect(split.hard, `${name} ${angle}°`).toBeGreaterThanOrEqual(prototypeMin.detail)
      expect(split.apart, `${name} ${angle}°`).toBeCloseTo(48 + Math.abs(k.r) * frame.height)
    }
  })
  it('允许：timetableSlab 从左边铺过来，右边停在解出来的位置', () => {
    const k = lean(12), frame = sizes.默认
    const spec = (timetableSlab() as Place)(frame, k)
    expect(spec.l).toBeNull()
    expect(spec.r).toBe(timetableSplit(frame, k.r)!.at)
  })
  it('拒绝：放不下两列 320 时上下叠，板停到右边外面', () => {
    const frame = { width: 700, height: 500 }
    expect(timetableSplit(frame, lean(20).r)).toBeNull()
    const spec = (timetableSlab() as Place)(frame, lean(20))
    expect(spec.r).toBeNull()
  })
  it('允许：ListDetail detailOn="slab" detailSide="start" 是时间表，详情在板上，清单的选中行伸向右边的板边', () => {
    const { container } = onSlab(timetableSlab(), <ListDetail detailOn="slab" detailSide="start" list={<button>15:30</button>} detail={<p>喝水</p>} />)
    const root = container.querySelector('[data-layout="list-detail"]') as HTMLElement
    expect(root.dataset.prototype).toBe('timetable')
    expect(root.querySelector('.b-list-detail-detail')!.getAttribute('data-surface')).toBe('slab')
    expect(root.querySelector('.b-reach')!.getAttribute('data-edge')).toBe('r')
  })
})

describe('ListDetail 的参数', () => {
  it.each([
    [{}, undefined],
    [{ listWidth: 300 }, undefined],
    [{ listWidth: 300, detailOn: 'slab' }, undefined],
    [{ detailOn: 'paper' }, 'reading'],
    [{ detailOn: 'paper', listShare: 0.3 }, 'reading'],
    [{ detailOn: 'slab', detailSide: 'start' }, 'timetable'],
    [{ detailOn: 'slab', detailSide: 'start', listShare: shareRange.max }, 'timetable'],
  ] as const)('允许：%o → %s', (props, prototype) => {
    expect(listDetailPrototype(props)).toEqual(prototype ? { prototype } : {})
  })
  it.each([
    [{ listWidth: 300, listShare: 0.3, detailOn: 'paper' }, 'listWidth 和 listShare 只给一个'],
    [{ detailOn: 'paper', listShare: 0.9 }, '不在'],
    [{ detailOn: 'paper', listShare: 0.1 }, '不在'],
    [{ detailOn: 'paper', listShare: Number.NaN }, '不在'],
    [{ listShare: 0.3 }, 'listShare 只给'],
    [{ detailSide: 'start' }, 'detailSide="start"'],
    [{ detailOn: 'paper', detailSide: 'start' }, 'detailSide="start"'],
    [{ detailOn: 'paper', listWidth: 280 }, '纸面阅读的清单按份额'],
    [{ detailOn: 'slab', detailSide: 'start', listWidth: 280 }, '时间表的清单按份额'],
  ] as const)('拒绝：%o', (props, message) => {
    expect(listDetailPrototype(props).problem).toContain(message)
    expect(() => onSlab(null, <ListDetail {...props} list={null} detail={null} />)).toThrow(message)
  })
  it('旧用法不变：detailOn="slab" 加 listWidth 照旧是清单在左、详情在板上，没有原型标记', () => {
    const { container } = onSlab(listDetailSlab(300), <ListDetail listWidth={300} detailOn="slab" list={<button>宏</button>} detail={<p>详情</p>} />)
    const root = container.querySelector('[data-layout="list-detail"]') as HTMLElement
    expect(root.hasAttribute('data-prototype')).toBe(false)
    expect(root.querySelector('.b-list-detail-detail')!.getAttribute('data-surface')).toBe('slab')
    expect(root.querySelector('.b-reach')!.getAttribute('data-edge')).toBe('l')
    expect(root.querySelector('.b-list-detail-foot')).toBeNull()
  })
})

describe('清单按份额、详情在板上（宏）', () => {
  it('清单占大头，详情先保住它要的宽；窗口宽了两边一起变', () => {
    const at = (width: number, height: number) => listDetailSplit({ share: 0.56 }, { width, height }, 0.2126)!
    const small = at(960, 516), usual = at(1180, 656), large = at(1728, 956)
    expect(small.hard).toBe(detailWant)
    for (const split of [usual, large]) expect(split.rows / (split.rows + split.hard)).toBeCloseTo(0.56, 2)
    expect(large.hard).toBeGreaterThan(usual.hard)
  })
})

describe('编辑画布 canvas', () => {
  it('允许：SlabPanel canvas 是一页的布局，题头在纸上，画布穿板的颜色，动作排在画布下', () => {
    const { container } = onSlab(null, <SlabPanel canvas big title="喝水提醒" reading="5.60" foot={<ActionRow spread><Button>重置选区</Button><Button>用于提醒</Button></ActionRow>}><div>波形</div></SlabPanel>)
    const root = container.querySelector('[data-layout="canvas"]') as HTMLElement
    expect(root.dataset.prototype).toBe('canvas')
    expect(root.hasAttribute('data-surface')).toBe(false)
    expect(root.querySelector('.b-editcanvas')!.getAttribute('data-surface')).toBe('slab')
    expect(root.querySelector('output')!.hasAttribute('data-big')).toBe(true)
    expect(root.querySelector('.b-action-row')!.hasAttribute('data-spread')).toBe(true)
  })
  it('允许：side 是画布旁边一栏，在纸上；画布还是那一块；不给 side 就没有这一层', () => {
    const { container } = onSlab(null, <SlabPanel canvas title="扳机" side={<p>参数</p>}><div>曲线</div></SlabPanel>)
    const split = container.querySelector('.b-editcanvas-split')!
    expect([...split.children].map(child => child.className)).toEqual(['b-editcanvas', 'b-editcanvas-side'])
    expect(split.querySelector('.b-editcanvas-side')!.closest('[data-surface="slab"]')).toBeNull()
    expect(onSlab(null, <SlabPanel canvas title="语音"><div /></SlabPanel>).container.querySelector('.b-editcanvas-split')).toBeNull()
  })
  it('拒绝：side 没有 canvas', () => {
    expect(() => onSlab(null, <SlabPanel title="x" side={<p />}><div /></SlabPanel>)).toThrow('side 要和 canvas 一起给')
  })
  it('拒绝：canvas 和 stage 同时给', () => {
    expect(() => onSlab(null, <SlabPanel canvas stage title="x"><div /></SlabPanel>)).toThrow('canvas 和 stage 只给一个')
  })
  it('旧用法不变：不给 canvas 的 SlabPanel 照旧站在板上，读数是标题那一档', () => {
    const { container } = onSlab(null, <SlabPanel title="音圈" reading="3"><div /></SlabPanel>)
    expect(container.querySelector('[data-layout="canvas"]')).toBeNull()
    expect(container.querySelector('.b-slab-panel')!.getAttribute('data-surface')).toBe('slab')
    expect(container.querySelector('output')!.hasAttribute('data-big')).toBe(false)
  })
})

describe('场景页收起选项 folded', () => {
  it('允许：收起时没有选项列，场景占满', () => {
    const { container } = onSlab(boardSlab(), <SceneLayout folded label="作画" scene={() => <div />} side={<button>线宽</button>} />)
    const scene = container.querySelector('[data-layout="scene"]')!
    expect(scene.hasAttribute('data-folded')).toBe(true)
    expect(scene.querySelector('.b-scene-side')).toBeNull()
  })
  it('旧用法不变：不给 folded 照旧有选项列', () => {
    const { container } = onSlab(sceneSlab(), <SceneLayout label="作画" scene={() => <div />} side={<button>线宽</button>} />)
    expect(container.querySelector('.b-scene-side')).not.toBeNull()
    expect(container.querySelector('[data-folded]')).toBeNull()
  })
})

describe('规则 prototype（页面不自己标构图、不量栏）', () => {
  const rule = rules.find(rule => rule.id === 'prototype')!
  it('管页面的 .tsx 和 .css，不管积木', () => {
    expect(rule.applies('ui/src/components/MemosView.tsx')).toBe(true)
    expect(rule.applies('ui/src/components/memos.css')).toBe(true)
    expect(rule.applies('ui/src/blocks/layout.tsx')).toBe(false)
  })
  it.each([
    '<ListDetail detailOn="paper" listShare={0.3} list={list} detail={detail} />',
    '<OverviewFigure board label={name} figure={figure} left={l} right={r} empty={e} />',
    '.memo-body { max-width: 40em; }',
    '// data-layout="canvas" 是积木标的',
    '.profile-board { height: var(--b-pane, auto); }',
    '.memo-text { max-width: var(--b-measure); }',
    "<div className=\"controller-figure\" data-layout={span ? 'wide' : 'list'}>",
  ])('允许：%s', text => { expect(rule.lines(text, 'ui/src/components/X.tsx')).toEqual([]) })
  it.each([
    '<div data-layout="canvas">',
    '<section data-prototype="reading">',
    "<div data-layout='list-detail'>",
    '.memo { --b-list: 300px; }',
    '.memo-list { --b-pane: 400px; }',
    "<div style={{ ['--b-pane' as string]: '300px' }}>",
    "element.style.setProperty('--b-measure', '600px')",
  ])('拒绝：%s', text => { expect(rule.lines(text, 'ui/src/components/X.tsx')).toEqual([1]) })
})
