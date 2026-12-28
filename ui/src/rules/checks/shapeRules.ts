// SHAPE-01 · 形状扫描的规则（design.md §3.17 的表 S1–S10）。纯函数，测试在 node 里跑（shape.test.ts，每条规则一页故意做错的夹具）；
// 页面上的取数在 shape.ts，谁可以是什么形登记在 ../shapes.ts。只给预览页和测试用，不进正式包。
import type { Box } from './geometry'

/**
 * 每条规则一个开关，只在这里登记。`on: false` 的照样量、照样打出处数，只是不算失败；哪张卡做完就由哪张卡把它打开，
 * 打开时处数必须是零。S9 是原生的 Swift 测试，不在网页的扫描里。
 */
export const shapeRules = [
  { id: 'S1', name: '圆角在阶梯上', on: true, card: 'SHAPE-04、SHAPE-08' },
  { id: 'S2', name: '一个角度', on: true, card: 'SHAPE-03' },
  { id: 'S3', name: '斜的只有四样', on: true, card: 'SHAPE-03、SHAPE-04、SHAPE-06' },
  { id: 'S4', name: '同物一形', on: true, card: 'SHAPE-04' },
  { id: 'S5', name: '焦点跟形', on: true, card: 'SHAPE-05' },
  { id: 'S6', name: '不垫方底', on: true, card: 'SHAPE-03' },
  { id: 'S7', name: '文字列直', on: true, card: 'SHAPE-02' },
  { id: 'S8', name: '影子跟形', on: true, card: 'SHAPE-02' },
  { id: 'S9', name: '客场的壳', on: false, card: 'SHAPE-10（原生，Swift 测试）', native: true },
  { id: 'S10', name: '下拉一种', on: true, card: 'SHAPE-06' },
] as const satisfies readonly { id: string; name: string; on: boolean; card: string; native?: boolean }[]
export type RuleId = (typeof shapeRules)[number]['id']
export const ruleOn = (id: RuleId): boolean => shapeRules.find(rule => rule.id === id)!.on

// ── 轮廓 ──────────────────────────────────────────────────────────────────────
/** rect 直角 · slant 斜片（两头切）· half 一头直一头斜 · token 6px 圆角 · hud 10px 圆角 · round 别的圆角 · pill 胶囊 · circle 圆 · odd 别的多边形 */
export type Kind = 'rect' | 'slant' | 'half' | 'token' | 'hud' | 'round' | 'pill' | 'circle' | 'odd'
/** `left` / `right`：斜头的角度（度，正：上边比下边靠右）。`r`：圆角。 */
export interface Outline { kind: Kind; r?: number; left?: number; right?: number }
/** 一家：斜对斜、直对直、圆角对圆角、圆对圆。 */
export type Family = 'rect' | 'slant' | 'round' | 'pill' | 'odd'
export const family = (kind: Kind): Family =>
  kind === 'half' || kind === 'slant' ? 'slant' : kind === 'token' || kind === 'hud' || kind === 'round' ? 'round' : kind === 'circle' || kind === 'pill' ? 'pill' : kind
export const slanted = (outline: Outline | undefined): boolean => !!outline && family(outline.kind) === 'slant'
const zh: Record<Family, string> = { rect: '直角', slant: '斜', round: '圆角', pill: '圆/胶囊', odd: '异形' }

/** 算出来的一段长度（`calc(42px * 0.21)`、`100%`、`calc(100% - 8.4px)`）→ px。认不出来时 NaN。 */
export function length(token: string, size: number): number {
  const expr = token.replace(/calc/g, '').replace(/(-?\d*\.?\d+(?:e-?\d+)?)%/g, (_, n) => `(${n}*${size}/100)`).replace(/px/g, '')
  if (!/^[\d\s.+\-*/()e]+$/.test(expr)) return NaN
  try { return Number(Function(`"use strict"; return (${expr})`)()) } catch { return NaN }
}
function splitTop(text: string, sep: string): string[] {
  const out: string[] = []; let depth = 0, cur = ''
  for (const ch of text) { if (ch === '(') depth++; if (ch === ')') depth--; if (ch === sep && depth === 0) { out.push(cur.trim()); cur = '' } else cur += ch }
  if (cur.trim()) out.push(cur.trim())
  return out
}
/** `polygon(…)` → 点（px）。不是 polygon 或读不出来：null。 */
export function polygon(clip: string, width: number, height: number): [number, number][] | null {
  const m = /^polygon\((.*)\)$/s.exec(clip.trim())
  if (!m) return null
  const points = splitTop(m[1].replace(/^(nonzero|evenodd)\s*,/, ''), ',').map(pair => { const [x, y] = splitTop(pair, ' '); return [length(x, width), length(y ?? '', height)] as [number, number] })
  return points.length && points.every(p => p.every(Number.isFinite)) ? points : null
}

/** 一层画出来的轮廓：先看 clip-path（切角），没有就看圆角。 */
export function outlineOf(style: { clipPath: string; radii: readonly number[]; percent: boolean }, width: number, height: number): Outline {
  if (style.clipPath && style.clipPath !== 'none') {
    const points = polygon(style.clipPath, width, height)
    if (!points) return { kind: style.clipPath.startsWith('inset') ? 'rect' : 'odd' }
    const top = points.filter(p => p[1] < height / 2), bottom = points.filter(p => p[1] >= height / 2)
    if (points.length !== 4 || top.length !== 2 || bottom.length !== 2) {
      const upright = points.every((p, i) => { const q = points[(i + 1) % points.length]; return Math.abs(p[0] - q[0]) < 0.6 || Math.abs(p[1] - q[1]) < 0.6 })
      return { kind: upright ? 'rect' : 'odd' }
    }
    const byX = (list: [number, number][]) => [...list].sort((a, b) => a[0] - b[0])
    const [tl, tr] = byX(top), [bl, br] = byX(bottom)
    const left = tl[0] - bl[0], right = tr[0] - br[0]
    // 角度按多边形自己的高算（区域的裁切会伸到框外面去）。
    const span = Math.max(1, Math.max(bl[1], br[1]) - Math.min(tl[1], tr[1]))
    const deg = (d: number) => Math.atan(d / span) * 180 / Math.PI
    const L = Math.abs(left) > 0.6, R = Math.abs(right) > 0.6
    if (!L && !R) return { kind: 'rect' }
    return { kind: L && R ? 'slant' : 'half', left: deg(left), right: deg(right) }
  }
  const r = Math.max(0, ...style.radii)
  if (r <= 0.5 && !style.percent) return { kind: 'rect' }
  if (style.percent || r >= Math.min(width, height) / 2 - 0.5) return { kind: Math.abs(width - height) <= 2 ? 'circle' : 'pill', r }
  return { kind: Math.abs(r - 6) <= 0.5 ? 'token' : Math.abs(r - 10) <= 0.5 ? 'hud' : 'round', r }
}

// ── 页面上量到的东西 ──────────────────────────────────────────────────────────
/** 登记过的身份（../shapes.ts）：可以是什么形、算哪一类。 */
export type Role = 'token' | 'write' | 'round' | 'slab' | 'tab' | 'primary' | 'reach' | 'row' | 'listRow' | 'combobox'
/** 画出来的样子：底色（合到下面那一层上以后的 r,g,b）和有没有全息的扫描线。 */
export interface Paint { color: [number, number, number]; scan: boolean }
export interface ShapeItem {
  id: number
  /** 最近的一个也量了的祖先。 */
  parent: number | null
  name: string
  box: Box
  /** 自己画的那一层；`pseudo`：盖满它的、画了东西的 ::before / ::after。 */
  own: Outline
  pseudo?: Outline
  /** 自己有底色（`color`：底色，给 S10 比）、边线几条、底线多粗。 */
  fill: boolean
  color?: string
  sides: number
  bottomLine?: number
  /** `box-shadow`：自己的、垫着的那一层的。`lifted`：filter 的影子（自己身上）。 */
  boxShadow: boolean
  pseudoBoxShadow?: boolean
  lifted: boolean
  roles: Role[]
  /** 所在的面（最近的 data-surface，没有是「底」）。 */
  surface?: string
  /** 行（role row）：在哪一列。 */
  column?: string
  /** 清单里选中的一行（aria-current / aria-selected）。 */
  current?: boolean
  /** SHAPE-FIX · 自己（或垫满它的那一层）画出来的底，和它所在的面看上去的样子（板：玻璃、辉光、扫描线都算上）。 */
  look?: Paint
  face?: Paint
  /** 焦点逐个走一遍时，焦点落在它上面的样子：画出来的那一层的轮廓、垫着的那层有没有 box-shadow、自己有没有 filter 的影子。 */
  focus?: { shape: Outline; boxShadow: boolean; lifted: boolean
    /** SHAPE-FIX · 替它画了伸过板边的那一条，它自己还画了一层（一圈光、一块底）：那一层的轮廓。 */
    extra?: Outline
    /** SHAPE-FIX · 整块换成光的焦点（能按的）外面还有一圈线（outline、一圈 box-shadow、边框、错开 1px 的投影）。 */
    line?: boolean
    /** 主题自己开了「焦点自动描边」（--focus-line，design.md §3 护栏 2）：这时那一圈线是该有的。 */
    themeLine?: boolean }
}
/** `walked`：真用手柄的方向键（↓）走到的站数（SHAPE-05，shape.ts 的 padWalk）。 */
export interface ShapePage { lean: number; items: ShapeItem[]; walked?: number }
export interface ShapeFinding { rule: RuleId; what: string; detail: string; box: Box }

/** 一件东西看上去的形：垫满的那一层有就是它，没有就是自己。 */
export const shapeOf = (item: ShapeItem): Outline => item.pseudo ?? item.own
const painted = (item: ShapeItem) => item.fill || item.sides > 0 || !!item.pseudo
/** 看上去一样：底色每一路差不过 3，扫描线有就都有。 */
export const samePaint = (a: Paint, b: Paint): boolean => a.scan === b.scan && a.color.every((v, i) => Math.abs(v - b.color[i]) <= 3)
const paintText = (p: Paint) => `rgb(${p.color.join(', ')})${p.scan ? ' + 扫描线' : ''}`

// ── 规则 ──────────────────────────────────────────────────────────────────────
type Judge = (page: ShapePage, byId: Map<number, ShapeItem>) => Omit<ShapeFinding, 'rule'>[]
const at = (item: ShapeItem, detail: string) => ({ what: item.name, detail, box: item.box })
const layers = (item: ShapeItem) => [...new Set([item.own, item.pseudo].filter((o): o is Outline => !!o))]
const ancestors = function* (item: ShapeItem, byId: Map<number, ShapeItem>) { for (let up = item.parent === null ? undefined : byId.get(item.parent); up; up = up.parent === null ? undefined : byId.get(up.parent)) yield up }

const judges: Record<Exclude<RuleId, 'S9'>, Judge> = {
  // S1 圆角只有 0、6、10、胶囊、圆；6 和 10 只在记号、写字处；胶囊和圆只在登记过的东西上。
  S1: ({ items }) => items.flatMap(item => layers(item).flatMap(o => {
    if (o.kind === 'round') return [at(item, `圆角 ${Math.round(o.r! * 10) / 10}px 不在阶梯上（0、6、10、胶囊、圆）`)]
    if ((o.kind === 'token' || o.kind === 'hud') && !item.roles.some(r => r === 'token' || r === 'write')) return [at(item, `${o.r}px 圆角只给记号和写字的地方`)]
    if ((o.kind === 'pill' || o.kind === 'circle') && !item.roles.includes('round')) return [at(item, '圆和胶囊只给登记过的东西（开关、色块、圆钮……）')]
    return []
  })),
  // S2 每个斜头的角度 = 主题斜度 ± 1°；两头平行。
  S2: ({ items, lean }) => items.flatMap(item => layers(item).filter(o => slanted(o) && item.box.bottom - item.box.top >= 12).flatMap(o => {
    const out = (['left', 'right'] as const).filter(side => Math.abs(o[side]!) >= 0.5 && Math.abs(Math.abs(o[side]!) - Math.abs(lean)) > 1)
      .map(side => at(item, `${side === 'left' ? '左' : '右'}头 ${Math.abs(o[side]!).toFixed(1)}°，主题 ${Math.abs(lean).toFixed(1)}°`))
    if (o.kind === 'slant' && Math.sign(o.left!) !== Math.sign(o.right!)) out.push(at(item, `两头不平行：左 ${o.left!.toFixed(1)}° 右 ${o.right!.toFixed(1)}°`))
    return out
  })),
  // S3 切了角的只能是板和区域、选中的页签、主动作、碰到板边的行；一屏的主动作不多于一个。
  S3: ({ items }) => {
    const out = items.filter(item => layers(item).some(slanted) && !item.roles.some(r => r === 'slab' || r === 'tab' || r === 'primary' || r === 'reach'))
      .map(item => at(item, '切了角，但不是板、选中的页签、主动作、碰到板边的行'))
    const primaries = items.filter(item => item.roles.includes('primary'))
    if (primaries.length > 1) out.push(...primaries.slice(1).map(item => at(item, `一屏有 ${primaries.length} 个主动作（最多一个）`)))
    return out
  },
  // S4 一件东西（和贴着它、差不多大的外层）的底、边线、垫着的一层是同一个轮廓。
  S4: ({ items }, byId) => {
    const out: Omit<ShapeFinding, 'rule'>[] = []
    for (const item of items) {
      const tall = item.box.bottom - item.box.top
      if (item.pseudo && (item.fill || item.sides) && tall <= 72 && family(item.own.kind) !== family(item.pseudo.kind))
        out.push(at(item, `自己的${item.fill ? '底' : '边线'}是${zh[family(item.own.kind)]}，垫着的一层是${zh[family(item.pseudo.kind)]}`))
      if (!painted(item) || tall > 72) continue
      let depth = 0
      for (const outer of ancestors(item, byId)) {
        if (++depth > 3) break
        if (!painted(outer)) continue
        const b = item.box, o = outer.box
        if (Math.abs((o.bottom - o.top) - tall) > 12 || Math.abs(o.left - b.left) > 16 || Math.abs(o.right - b.right) > 16) break
        // 外层自己切了角：里面的被它一起切，看上去就是一个形。
        if (slanted(outer.own)) break
        if (family(shapeOf(outer).kind) !== family(shapeOf(item).kind)) out.push(at(item, `里面是${zh[family(shapeOf(item).kind)]}，贴着它的 ${outer.name} 是${zh[family(shapeOf(outer).kind)]}`))
        break
      }
    }
    // SHAPE-FIX · 同一行上一个直角框加一条斜片：伸过板边的那一条（reach）画着，清单里同一行自己还画了一层直的（底、一圈、边线、垫着的一层）。
    for (const band of items.filter(item => item.roles.includes('reach'))) {
      for (const row of items) {
        if (row === band || !row.roles.includes('listRow') || Math.abs(row.box.top - band.box.top) > 2 || Math.abs(row.box.bottom - band.box.bottom) > 2) continue
        if (row.box.right <= band.box.left || row.box.left >= band.box.right || slanted(shapeOf(row))) continue
        if (row.fill || row.boxShadow || row.pseudo || row.sides >= 2) out.push(at(row, `同一行上伸过板边的是一条斜片，它自己还画了一个${zh[family(shapeOf(row).kind)]}的框：两个轮廓`))
      }
    }
    return out
  },
  // S5 焦点落上去以后，光的轮廓和对象的轮廓是一家。
  S5: ({ items }) => items.flatMap(item => !item.focus ? []
    : item.focus.extra ? [at(item, `焦点是两个轮廓：伸过板边的一条斜片，加它自己的一个${zh[family(item.focus.extra.kind)]}的框`)]
      : family(item.focus.shape.kind) !== family(shapeOf(item).kind) ? [at(item, `对象是${zh[family(shapeOf(item).kind)]}，焦点是${zh[family(item.focus.shape.kind)]}`)]
        : item.focus.line && !item.focus.themeLine ? [at(item, '能按的焦点整块换成光，外面多了一圈线（主题没开焦点描边）')] : []),
  // S6 斜片后面最近的一层有色的底（多大都算：动作排那样为了盖住滚动内容垫的也是），看上去不是它所在的面，报（SHAPE-FIX）。
  S6: ({ items }, byId) => items.filter(item => slanted(shapeOf(item)) && (item.fill || item.pseudo)).flatMap(item => {
    for (const outer of ancestors(item, byId)) {
      if (!outer.look) continue
      return outer.face && !samePaint(outer.look, outer.face) ? [at(item, `后面垫着 ${outer.name}：${paintText(outer.look)}，它所在的面是 ${paintText(outer.face)}`)] : []
    }
    return []
  }),
  // S7 同一列里各行的左边（和右边）在一条竖线上，差不超过 1px。
  S7: ({ items }) => {
    const columns = new Map<string, ShapeItem[]>()
    for (const item of items) if (item.roles.includes('row') && item.column) (columns.get(item.column) ?? columns.set(item.column, []).get(item.column)!).push(item)
    const out: Omit<ShapeFinding, 'rule'>[] = []
    for (const [column, rows] of columns) {
      if (rows.length < 2) continue
      for (const side of ['left', 'right'] as const) {
        const xs = rows.map(row => row.box[side]), line = median(xs)
        for (const row of rows) if (Math.abs(row.box[side] - line) > 1) out.push(at(row, `${column} 里这一行的${side === 'left' ? '左' : '右'}边差 ${Math.round(row.box[side] - line)}px`))
      }
    }
    return out
  },
  // S8 切过角的用 filter 的影子，不用 box-shadow；板、清单里选中或有焦点的行要有影子。
  S8: ({ items }) => items.flatMap(item => {
    const out: Omit<ShapeFinding, 'rule'>[] = []
    if (slanted(item.own) && item.boxShadow) out.push(at(item, '切过角，影子要用 filter，不用 box-shadow'))
    if (item.pseudo && slanted(item.pseudo) && item.pseudoBoxShadow) out.push(at(item, '垫着的一层切过角，影子要用 filter，不用 box-shadow'))
    if (item.focus && slanted(item.focus.shape) && item.focus.boxShadow) out.push(at(item, '焦点的一层切过角，影子要用 filter，不用 box-shadow'))
    if (item.roles.includes('slab') && item.name.startsWith('svg') && !item.lifted) out.push(at(item, '板没有影子'))
    if (item.roles.includes('listRow') && item.current && !item.lifted) out.push(at(item, '清单里选中的行没有浮起来的影子'))
    if (item.roles.includes('listRow') && item.focus && !item.focus.lifted) out.push(at(item, '清单里有焦点的行没有浮起来的影子'))
    return out
  }),
  // S10 所有下拉（combobox 和开清单的触发）是同一个形；同一个面上同一个底色、同一条底线。
  S10: ({ items }) => {
    const boxes = items.filter(item => item.roles.includes('combobox'))
    const out: Omit<ShapeFinding, 'rule'>[] = []
    const shape = majority(boxes.map(item => family(shapeOf(item).kind)))
    for (const item of boxes) if (family(shapeOf(item).kind) !== shape) out.push(at(item, `下拉是${zh[family(shapeOf(item).kind)]}，别的是${zh[shape!]}`))
    const surfaces = new Map<string, ShapeItem[]>()
    for (const item of boxes) (surfaces.get(item.surface ?? '') ?? surfaces.set(item.surface ?? '', []).get(item.surface ?? '')!).push(item)
    for (const group of surfaces.values()) {
      const look = majority(group.map(item => `${item.color ?? '无底'}|${item.bottomLine ?? 0}`))
      for (const item of group) if (`${item.color ?? '无底'}|${item.bottomLine ?? 0}` !== look) out.push(at(item, `同一个面上别的下拉是 ${look}，它是 ${item.color ?? '无底'}|${item.bottomLine ?? 0}`))
    }
    return out
  },
}

function median(values: number[]): number { const sorted = [...values].sort((a, b) => a - b); return sorted[Math.floor((sorted.length - 1) / 2)] }
function majority<T>(values: T[]): T | undefined {
  const counts = new Map<T, number>()
  for (const v of values) counts.set(v, (counts.get(v) ?? 0) + 1)
  return [...counts].sort((a, b) => b[1] - a[1])[0]?.[0]
}

/** 一页的全部违规（开着的和关着的都量，跑的脚本按开关算失败）。 */
export function judgeShapes(page: ShapePage): ShapeFinding[] {
  const byId = new Map(page.items.map(item => [item.id, item]))
  return (Object.keys(judges) as (keyof typeof judges)[]).flatMap(rule => judges[rule](page, byId).map(found => ({ rule, ...found })))
}
