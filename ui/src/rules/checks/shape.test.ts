// SHAPE-01: the shape scan's rules (design.md §3.17 S1–S10). Each rule gets a page made wrong on purpose — what the
// browser side (shape.ts) would read off it — and must report it; the same page made right reports nothing.
import { describe, expect, it } from 'vitest'
import { judgeShapes, outlineOf, shapeRules, type Outline, type Role, type RuleId, type ShapeItem, type ShapePage } from './shapeRules'

const lean = 12, k = Math.tan(lean * Math.PI / 180)
const rect: Outline = { kind: 'rect' }
/** A parallelogram leaning like the theme, cut by its own height (or by `height` when cut wrong). */
const slant = (own: number, cutBy = own): Outline => outlineOf({ clipPath: `polygon(${cutBy * k}px 0px, 100% 0px, calc(100% - ${cutBy * k}px) 100%, 0px 100%)`, radii: [0], percent: false }, 200, own)
const radius = (r: number, w = 120, h = 42): Outline => outlineOf({ clipPath: 'none', radii: [r, r, r, r], percent: false }, w, h)

let next = 0
function item(over: Partial<ShapeItem> & { box?: ShapeItem['box'] }): ShapeItem {
  return { id: next++, parent: null, name: `div#${next}`, box: { left: 0, top: 0, right: 200, bottom: 42 }, own: rect, fill: true, sides: 0, boxShadow: false, lifted: false, roles: [], ...over }
}
const page = (...items: ShapeItem[]): ShapePage => ({ lean, items })
const rules = (p: ShapePage, rule: RuleId) => judgeShapes(p).filter(found => found.rule === rule)

describe('形状扫描的轮廓', () => {
  it('reads a cut by the element\'s own height as the theme\'s angle, a cut by a fixed 42px on a taller one as shallower', () => {
    expect(slant(42).left).toBeCloseTo(lean, 1)
    expect(Math.abs(slant(56, 42).left!)).toBeCloseTo(9.0, 0)
    expect(slant(42).kind).toBe('slant')
  })
  it('reads the radius ladder: 6 a token, 10 a hud, the rest round; half the height a pill', () => {
    expect([radius(6).kind, radius(10).kind, radius(4).kind, radius(21).kind, radius(20, 40, 40).kind]).toEqual(['token', 'hud', 'round', 'pill', 'circle'])
  })
})

describe('形状扫描的规则：每条一页故意做错的夹具', () => {
  it('S1 圆角在阶梯上', () => {
    const wrong = page(item({ own: radius(4) }), item({ own: radius(6) }), item({ own: radius(21) }))
    expect(rules(wrong, 'S1')).toHaveLength(3)
    expect(rules(page(item({ own: radius(6), roles: ['token'] }), item({ own: radius(10), roles: ['write'] }), item({ own: radius(21), roles: ['round'] })), 'S1')).toEqual([])
  })
  it('S2 一个角度', () => {
    expect(rules(page(item({ own: slant(56, 42), box: { left: 0, top: 0, right: 200, bottom: 56 } })), 'S2').length).toBeGreaterThan(0)
    const opposite = outlineOf({ clipPath: `polygon(${42 * k}px 0px, calc(100% - ${42 * k}px) 0px, 100% 100%, 0px 100%)`, radii: [0], percent: false }, 200, 42)
    expect(rules(page(item({ own: opposite })), 'S2').some(found => found.detail.includes('不平行'))).toBe(true)
    expect(rules(page(item({ own: slant(42) })), 'S2')).toEqual([])
  })
  it('S3 斜的只有四样', () => {
    expect(rules(page(item({ own: slant(42), name: 'button.ui-button--outline' })), 'S3')).toHaveLength(1)
    expect(rules(page(item({ own: slant(42), roles: ['primary'] }), item({ own: slant(42), roles: ['primary'] })), 'S3')).toHaveLength(1)
    expect(rules(page(item({ own: slant(42), roles: ['primary'] }), item({ own: slant(42), roles: ['tab'] }), item({ pseudo: slant(64), roles: ['reach'] })), 'S3')).toEqual([])
  })
  it('S4 同物一形', () => {
    expect(rules(page(item({ own: rect, pseudo: slant(42) })), 'S4')).toHaveLength(1)
    const outer = item({ own: rect, sides: 1, box: { left: 0, top: 0, right: 210, bottom: 44 } })
    expect(rules(page(outer, item({ parent: outer.id, own: slant(42), box: { left: 4, top: 1, right: 206, bottom: 43 } })), 'S4')).toHaveLength(1)
    expect(rules(page(item({ own: slant(42), pseudo: slant(42) })), 'S4')).toEqual([])
  })
  it('S4 同物一形：同一行上一个直角框加一条斜片（SHAPE-FIX，随手记选中的一行）', () => {
    const band = item({ own: slant(64), roles: ['reach'], fill: true, box: { left: 0, top: 260, right: 520, bottom: 324 } })
    // The row itself still paints a straight box (its own 板 fill, a frame) under the band that runs past the slab's edge.
    const row = item({ roles: ['listRow', 'row'], fill: true, box: { left: 16, top: 260, right: 356, bottom: 324 } })
    expect(rules(page(band, row), 'S4')).toHaveLength(1)
    expect(rules(page(band, item({ roles: ['listRow', 'row'], fill: false, box: row.box })), 'S4')).toEqual([])
  })
  it('S5 焦点跟形', () => {
    expect(rules(page(item({ own: rect, focus: { shape: slant(42), boxShadow: false, lifted: true } })), 'S5')).toHaveLength(1)
    expect(rules(page(item({ own: radius(6), roles: ['write'], focus: { shape: radius(6), boxShadow: false, lifted: false } })), 'S5')).toEqual([])
    // SHAPE-FIX: a tall row lit by its band past the slab's edge that also rings itself (the 12-11 随手记 screenshot).
    expect(rules(page(item({ own: rect, fill: false, roles: ['listRow'], focus: { shape: rect, boxShadow: false, lifted: true, extra: rect } })), 'S5')).toHaveLength(1)
    expect(rules(page(item({ own: rect, fill: false, roles: ['listRow'], focus: { shape: rect, boxShadow: false, lifted: true } })), 'S5')).toEqual([])
    // SHAPE-FIX: a pressable lit whole with an ink line around it (the 12-20 purple shots: 晨跑, 随手记设置) while the
    // theme's focus line (guard 2) is off — only writable things and objects get a line.
    const row = { own: rect, fill: false, roles: ['listRow'] as Role[] }
    expect(rules(page(item({ ...row, focus: { shape: rect, boxShadow: false, lifted: true, line: true, themeLine: false } })), 'S5')).toHaveLength(1)
    expect(rules(page(item({ ...row, focus: { shape: rect, boxShadow: false, lifted: true, line: true, themeLine: true } })), 'S5')).toEqual([])
  })
  it('S6 不垫方底', () => {
    const slab = { color: [224, 221, 252] as [number, number, number], scan: false }
    // The 12-11 随手记 action row: far bigger than the slanted 保存 (so the old 「只大一圈」 rule missed it), in the slab's
    // plain glass colour while the glowing slab around it is denser.
    const row = item({ own: rect, box: { left: 567, top: 637, right: 1140, bottom: 703 }, look: { color: [230, 228, 253], scan: false }, face: slab })
    expect(rules(page(row, item({ parent: row.id, own: slant(42), roles: ['primary'], box: { left: 567, top: 649, right: 650, bottom: 691 } })), 'S6')).toHaveLength(1)
    // On a 全息 slab: the right colour without the scan lines is still a block.
    const flatOnHolo = item({ own: rect, box: row.box, look: { color: [229, 226, 253], scan: false }, face: { color: [229, 226, 253], scan: true } })
    expect(rules(page(flatOnHolo, item({ parent: flatOnHolo.id, own: slant(42), box: { left: 567, top: 649, right: 650, bottom: 691 } })), 'S6')).toHaveLength(1)
    const same = item({ own: rect, box: row.box, look: { color: [224, 222, 252], scan: false }, face: slab })
    expect(rules(page(same, item({ parent: same.id, own: slant(42), box: { left: 567, top: 649, right: 650, bottom: 691 } })), 'S6')).toEqual([])
  })
  it('S7 文字列直', () => {
    // The old 斜排: each row of the list steps back from the slab's edge, so the right ends make a staircase.
    const stairs = [529, 529, 490, 471, 452].map((right, i) => item({ roles: ['row'], column: 'list', box: { left: 16, top: i * 52, right, bottom: i * 52 + 52 } }))
    expect(rules(page(...stairs), 'S7').length).toBeGreaterThan(0)
    const straight = [0, 1, 2, 3].map(i => item({ roles: ['row'], column: 'list', box: { left: 16, top: i * 52, right: 452, bottom: i * 52 + 52 } }))
    expect(rules(page(...straight), 'S7')).toEqual([])
  })
  it('S8 影子跟形', () => {
    expect(rules(page(item({ own: slant(42), boxShadow: true })), 'S8')).toHaveLength(1)
    expect(rules(page(item({ name: 'svg.b-slab', roles: ['slab'], lifted: false })), 'S8')).toHaveLength(1)
    expect(rules(page(item({ roles: ['listRow', 'row'], current: true, lifted: false })), 'S8')).toHaveLength(1)
    expect(rules(page(item({ roles: ['listRow', 'row'], focus: { shape: slant(52), boxShadow: false, lifted: false } })), 'S8')).toHaveLength(1)
    expect(rules(page(item({ name: 'svg.b-slab', roles: ['slab'], lifted: true }), item({ roles: ['listRow'], current: true, lifted: true, pseudo: slant(52), focus: { shape: slant(52), boxShadow: false, lifted: true } })), 'S8')).toEqual([])
  })
  it('S10 下拉一种', () => {
    const select = (over: Partial<ShapeItem>) => item({ roles: ['combobox'], color: 'rgb(238, 240, 244)', bottomLine: 2, ...over })
    expect(rules(page(select({}), select({}), select({ own: slant(42) })), 'S10').length).toBeGreaterThan(0)
    expect(rules(page(select({}), select({}), select({ color: 'rgb(255, 255, 255)' })), 'S10')).toHaveLength(1)
    expect(rules(page(select({}), select({}), select({ surface: 'slab', color: 'rgb(47, 127, 248)' })), 'S10')).toEqual([])
  })
})

describe('形状规则的开关', () => {
  it('has one switch per rule of §3.17, each naming the card that turns it on; S9 is the native one', () => {
    expect(shapeRules.map(rule => rule.id)).toEqual(['S1', 'S2', 'S3', 'S4', 'S5', 'S6', 'S7', 'S8', 'S9', 'S10'])
    for (const rule of shapeRules) expect(rule.card).toMatch(/^SHAPE-\d\d/)
    expect(shapeRules.filter(rule => 'native' in rule).map(rule => rule.id)).toEqual(['S9'])
  })
})
