// SHAPE-01 · 形状扫描的取数（design.md §3.17）：在预览页里读每个画了东西的元素算出来的轮廓（切角的多边形、圆角、
// 垫满的伪元素），再把焦点逐个放到每个能走到的东西上量一遍。规则在 shapeRules.ts，身份在 ../shapes.ts。
// 由 collect.ts 的 run() 调；只给预览页和测试用，不进正式包。
import { slabOf } from '../../blocks/Slab'
import { markFocus } from '../../blocks/slice'
import { shapeColumns, shapeRoles } from '../shapes'
import type { Box } from './geometry'
import { outlineOf, slanted, type Outline, type Paint, type Role, type ShapeItem, type ShapePage } from './shapeRules'

const controls = 'button, a[href], input:not([type="hidden"]), select, textarea, [contenteditable="true"], ' +
  '[role="button"], [role="switch"], [role="slider"], [role="tab"], [role="checkbox"], [role="radio"], [role="option"], [role="menuitem"], [role="combobox"], [role="textbox"]'
const visible = (element: Element) => element.checkVisibility({ opacityProperty: true, visibilityProperty: true })
const roles = Object.entries(shapeRoles).map(([role, { selectors }]) => [role as Role, selectors.join(', ')] as const)
const columnOf = shapeColumns.join(', ')

let pen: CanvasRenderingContext2D | null = null
type Rgba = [number, number, number, number]
const colors = new Map<string, Rgba>()
/** Any computed colour (rgb(), color(srgb …), a name) → r, g, b (0–255) and a (0–1), read back off a 1px canvas. */
function rgba(value: string): Rgba {
  if (!value || value === 'transparent' || value === 'none') return [0, 0, 0, 0]
  if (colors.has(value)) return colors.get(value)!
  pen ??= Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  let c: Rgba = [0, 0, 0, 0]
  if (pen) {
    pen.clearRect(0, 0, 1, 1); pen.fillStyle = 'rgba(0,0,0,0)'; pen.fillStyle = value; pen.fillRect(0, 0, 1, 1)
    const d = pen.getImageData(0, 0, 1, 1).data
    // A faint colour reads back coarse (8 bits a channel), which is fine for telling faces apart.
    c = d[3] ? [d[0], d[1], d[2], d[3] / 255] : [0, 0, 0, 0]
  }
  colors.set(value, c)
  return c
}
const alpha = (value: string) => rgba(value)[3]
/** `top` laid over `under` (source-over). */
const over = (top: Rgba, under: Rgba): Rgba => {
  const a = top[3] + under[3] * (1 - top[3])
  if (!a) return [0, 0, 0, 0]
  return [0, 1, 2].map(i => (top[i] * top[3] + under[i] * under[3] * (1 - top[3])) / a).concat(a) as Rgba
}
const solid = (c: Rgba): [number, number, number] => [0, 1, 2].map(i => Math.round(c[i])) as [number, number, number]

const sideNames = ['top', 'right', 'bottom', 'left'] as const
function paint(style: CSSStyleDeclaration) {
  const fill = alpha(style.backgroundColor) >= 0.04 || style.backgroundImage !== 'none'
  const width = (side: string) => ['none', 'hidden'].includes(style.getPropertyValue(`border-${side}-style`)) || alpha(style.getPropertyValue(`border-${side}-color`)) < 0.1 ? 0 : parseFloat(style.getPropertyValue(`border-${side}-width`)) || 0
  const sides = sideNames.filter(side => width(side) > 0).length
  return { fill, sides, bottomLine: width('bottom'), boxShadow: style.boxShadow !== 'none', any: fill || sides > 0 || style.boxShadow !== 'none' }
}
const outline = (style: CSSStyleDeclaration, box: DOMRect): Outline => outlineOf({
  clipPath: style.clipPath,
  radii: ['top-left', 'top-right', 'bottom-right', 'bottom-left'].map(corner => parseFloat(style.getPropertyValue(`border-${corner}-radius`)) || 0),
  percent: style.borderTopLeftRadius.includes('%'),
}, box.width, box.height)

/** 盖满元素、画了东西的 ::before / ::after（焦点片、选中页签的板都是这样画的）。往外多铺一点的也算（动作排的底往下多铺一道）。 */
function cover(element: Element, box: DOMRect) {
  for (const which of ['::before', '::after'] as const) {
    const style = getComputedStyle(element, which)
    if (style.content === 'none' || style.display === 'none') continue
    const p = paint(style)
    if (!p.any) continue
    if (style.position === 'absolute' && sideNames.every(side => { const v = parseFloat(style.getPropertyValue(side)) || 0; return v <= 2 && v >= -16 }))
      return { shape: outline(style, box), boxShadow: p.boxShadow, style }
  }
  return null
}

// ── SHAPE-FIX · 看上去的样子（S6）──────────────────────────────────────────────
const scanned = (style: CSSStyleDeclaration) => style.backgroundImage.includes('repeating-linear-gradient')
/** The drop-shadows of a computed `filter`, in order: their colours. */
function shadows(filter: string): string[] {
  const out: string[] = []
  for (let at = filter.indexOf('drop-shadow('); at >= 0; at = filter.indexOf('drop-shadow(', at + 1)) {
    let depth = 0, end = at + 'drop-shadow'.length
    for (; end < filter.length; end++) { if (filter[end] === '(') depth++; else if (filter[end] === ')' && --depth === 0) break }
    const inner = filter.slice(at + 'drop-shadow('.length, end)
    out.push(inner.slice(0, inner.search(/\s-?\d*\.?\d+px/)).trim() || inner)
  }
  return out
}
/** The colour under an element: the nearest ancestor with a background, laid over the ones under it; white at the bottom. */
function ground(element: Element | null): Rgba {
  const layers: Rgba[] = []
  for (let up = element; up; up = up.parentElement) { const c = rgba(getComputedStyle(up).backgroundColor); if (c[3] > 0) { layers.push(c); if (c[3] >= 1) break } }
  return layers.reduceRight<Rgba>((under, top) => over(top, under), [255, 255, 255, 1])
}
/**
 * What the slab looks like in its middle: its glass fill over what is under it, the glow (drop-shadows of the fill, each
 * over what the one before made) showing through, and 全息's scan lines. Read off the slab the element stands over.
 */
function slabLook(element: Element): Paint | null {
  const svg = slabOf(element)
  const fill = svg?.querySelector('.b-slab-fill'), scan = svg?.querySelector('.b-slab-scan')
  if (!svg || !fill) return null
  let layer = rgba(getComputedStyle(fill).fill)
  for (const shadow of shadows(getComputedStyle(svg).filter)) { const c = rgba(shadow); layer = over(layer, [c[0], c[1], c[2], c[3] * layer[3]]) }
  return { color: solid(over(layer, ground(svg.parentElement))), scan: !!scan && getComputedStyle(scan).display !== 'none' }
}
const slabSurface = '[data-surface="slab"], .b-slab-panel, .b-context'
/** The face an element stands on: the slab as it looks, or the nearest surface's own ground. */
function faceOf(element: Element): Paint | undefined {
  const surface = element.parentElement?.closest(`[data-surface], .b-slab-panel, .b-context, .b-drawer-body`)
  if (surface?.matches(slabSurface)) return slabLook(element) ?? undefined
  return { color: solid(ground(surface ?? element.parentElement)), scan: false }
}
/** What an element paints as its ground: the layer that covers it, else its own background, over the face. */
function lookOf(style: CSSStyleDeclaration, under: CSSStyleDeclaration | undefined, face: Paint | undefined): Paint | undefined {
  const from = under && (alpha(under.backgroundColor) > 0 || scanned(under)) ? under : style
  const c = rgba(from.backgroundColor)
  if (!c[3] && !scanned(from)) return undefined
  return { color: solid(over(c, face ? [...face.color, 1] : [255, 255, 255, 1])), scan: scanned(from) }
}

const squash = (text: string, n = 14) => text.replace(/\s+/g, ' ').trim().replace(/\d+/g, '#').slice(0, n)
function describe(element: Element): string {
  const role = element.getAttribute('role') ?? element.tagName.toLowerCase()
  const name = [...element.classList].find(c => /^(b-|ds-|ui-)/.test(c)) ?? [...element.classList].find(c => !/[:[/]/.test(c)) ?? ''
  const label = squash(element.getAttribute('aria-label') ?? element.getAttribute('placeholder') ?? element.textContent ?? '')
  return `${role}${name ? `.${name}` : ''}${label ? `「${label}」` : ''}`
}
const boxOf = (r: DOMRect): Box => ({ left: Math.round(r.left), top: Math.round(r.top), right: Math.round(r.right), bottom: Math.round(r.bottom) })

/** 主题的斜度（度）：根上四个切角系数里最大的那个。 */
export function themeLean(): number {
  const root = getComputedStyle(document.documentElement)
  const cut = Math.max(...['tl', 'tr', 'br', 'bl'].map(k => Math.abs(parseFloat(root.getPropertyValue(`--cut-${k}`)) || 0)))
  return Math.round(Math.atan(cut) * 1800 / Math.PI) / 10
}

/** 浮起来的影子：自己身上 filter 的影子，或者（清单里伸过板边的行，SHAPE-02）替它画的那一条（.b-reach）上的。 */
function bandOf(element: Element): Element | undefined {
  const reach = element.getAttribute('data-reach')
  if (!reach) return undefined
  const row = element.getBoundingClientRect()
  return [...document.querySelectorAll(`.b-reach[data-reach="${reach}"]`)].find(band => {
    const box = band.getBoundingClientRect()
    return visible(band) && Math.abs(box.top - row.top) < 1 && Math.abs(box.bottom - row.bottom) < 1
  })
}
function lifted(element: Element, style: CSSStyleDeclaration): boolean {
  if (style.filter.includes('drop-shadow')) return true
  const band = bandOf(element)
  return !!band && getComputedStyle(band).filter.includes('drop-shadow')
}
/**
 * The focus on an element as drawn: its outline (a control cut by its own clip-path cuts the 光 behind it too), and —
 * when a band past the slab's edge lights it (SHAPE-02) — any layer the element still paints itself (SHAPE-FIX: a ring of
 * 光 around a tall row, a fill), which makes two outlines.
 */
function focusLook(element: Element) {
  const rect = element.getBoundingClientRect(), style = getComputedStyle(element), pseudo = cover(element, rect), own = outline(style, rect)
  const extra = bandOf(element) && (style.boxShadow !== 'none' || alpha(style.backgroundColor) >= 0.04 || pseudo) ? own : undefined
  const filled = element.getAttribute('data-pad-focus') === ''
  const line = filled && [style, pseudo?.style].some(s => !!s && lined(s))
  return { shape: slanted(own) ? own : pseudo?.shape ?? own, boxShadow: pseudo?.boxShadow ?? false, lifted: lifted(element, style), ...(extra ? { extra } : {}),
    ...(line ? { line, themeLine: alpha(style.getPropertyValue('--focus-line').trim()) >= 0.1 } : {}) }
}
/** Split a computed list (box-shadow, filter) at the commas between items, not those inside rgb(). */
function items(value: string): string[] {
  const out: string[] = []
  let depth = 0, from = 0
  for (let i = 0; i < value.length; i++) {
    if (value[i] === '(') depth++; else if (value[i] === ')') depth--
    else if (value[i] === ',' && !depth) { out.push(value.slice(from, i)); from = i + 1 }
  }
  return [...out, value.slice(from)].map(part => part.trim()).filter(Boolean)
}
const colorIn = (text: string) => text.match(/(rgba?|color|hsla?|oklch|lab)\([^)]*\)|#[0-9a-f]{3,8}\b|\b[a-z]+\b/i)?.[0] ?? ''
const lengths = (text: string) => (text.replace(/\([^)]*\)/g, '').match(/-?\d*\.?\d+px/g) ?? []).map(parseFloat)
/**
 * SHAPE-FIX · A line drawn around an element: an outline, a ring of box-shadow (no blur, some spread), borders on two or
 * more sides, or two or more hard 1–2px drop-shadows (how --focus-outline draws one). Transparent ones do not count.
 */
function lined(style: CSSStyleDeclaration): boolean {
  if (style.outlineStyle !== 'none' && parseFloat(style.outlineWidth) > 0 && alpha(style.outlineColor) >= 0.1) return true
  if (paint(style).sides >= 2) return true
  if (style.boxShadow !== 'none' && items(style.boxShadow).some(shadow => {
    const [, , blur = 0, spread = 0] = lengths(shadow)
    return blur === 0 && spread > 0 && alpha(colorIn(shadow)) >= 0.1
  })) return true
  const hard = [...style.filter.matchAll(/drop-shadow\(((?:[^()]|\([^)]*\))*)\)/g)].filter(([, inner]) => {
    const [x = 0, y = 0, blur = 0] = lengths(inner)
    return blur === 0 && Math.max(Math.abs(x), Math.abs(y)) <= 2 && Math.abs(x) + Math.abs(y) > 0 && alpha(colorIn(inner)) >= 0.1
  })
  return hard.length >= 2
}

/** 这一页上每个画了东西的元素（加上行、下拉、能走到的控件），量好轮廓；`walk`：焦点逐个走一遍。 */
export async function measureShapes(walk = true): Promise<ShapePage> {
  const items: ShapeItem[] = []
  const ids = new Map<Element, number>()
  const columns = new Map<Element, string>()
  for (const element of document.body.querySelectorAll('*')) {
    if (element.closest('[inert], [data-checks-marks]') || (element.closest('svg') && !(element instanceof SVGSVGElement && element.matches('[data-slab]')))) continue
    if (!visible(element)) continue
    const rect = element.getBoundingClientRect()
    if (rect.width < 6 || rect.height < 6 || rect.bottom < 0 || rect.top > innerHeight || rect.right < 0 || rect.left > innerWidth) continue
    const style = getComputedStyle(element)
    const own = paint(style), pseudo = cover(element, rect)
    const has = roles.filter(([, selector]) => element.matches(selector)).map(([role]) => role)
    const control = element.matches(controls) && !element.parentElement?.closest(controls)
    if (!own.any && style.clipPath === 'none' && !pseudo && !has.length && !control) continue
    let parent: number | null = null
    for (let up = element.parentElement; up && parent === null; up = up.parentElement) parent = ids.get(up) ?? null
    // S7 compares rows of one kind in one column (an option row's text sits further in than a form row's, by design).
    const host = has.includes('row') ? element.closest(columnOf) : null
    if (host && !columns.has(host)) columns.set(host, `${describe(host).split('「')[0]}#${columns.size + 1}`)
    const kind = host ? shapeRoles.row.selectors.find(selector => element.matches(selector)) : undefined
    const id = items.length
    ids.set(element, id)
    const face = own.fill || pseudo ? faceOf(element) : undefined, look = face ? lookOf(style, pseudo?.style, face) : undefined
    items.push({
      id, parent, name: describe(element), box: boxOf(rect),
      own: outline(style, rect), pseudo: pseudo?.shape, pseudoBoxShadow: pseudo?.boxShadow,
      fill: own.fill, color: own.fill ? style.backgroundColor : undefined, sides: own.sides, bottomLine: own.bottomLine,
      boxShadow: own.boxShadow, lifted: lifted(element, style), roles: has,
      surface: element.closest('[data-surface]')?.getAttribute('data-surface') ?? undefined,
      column: host ? `${columns.get(host)} ${kind}` : undefined,
      current: element.matches('[aria-current="true"], [aria-current="page"], [aria-selected="true"]') || undefined,
      ...(look ? { look, face } : {}),
    })
  }
  if (!walk) return { lean: themeLean(), items }
  await walkFocus(items, ids)
  const walked = await padWalk(items, ids)
  return { lean: themeLean(), items, walked }
}

/**
 * 焦点逐个走一遍：把焦点的记号（markFocus，手柄和鼠标共用的那一个）依次放到每个能走到的控件上，量它画出来的样子，再拿掉。
 * 不按方向键：无头的浏览器里没有手柄的引擎，键走不动；这样走到的是同一个样子（blocks.css 只认 data-pad-focus）。
 * 每一步等一个微任务：跟着焦点画的东西（清单伸过板边的那一条）由 MutationObserver 放好，它的回调排在前面。
 */
async function walkFocus(items: ShapeItem[], ids: Map<Element, number>) {
  for (const [element, id] of ids) {
    if (!(element instanceof HTMLElement) || !element.matches(controls) || element.parentElement?.closest(controls) || element.hasAttribute('data-pad-focus')) continue
    const done = markFocus(element)
    try {
      await Promise.resolve()
      items[id].focus = focusLook(element)
    } finally { done() }
  }
}

const frame = () => new Promise<void>(done => requestAnimationFrame(() => done()))
/**
 * SHAPE-05 · 真走一遍：方向键 ↓ 交给手柄层（pad/PadLayer.tsx 的键盘模拟，和手柄进同一个引擎），一站一站往下走到走不动，
 * 每一站量引擎自己画出来的焦点。上面的 walkFocus 量的是「每个控件被指着的样子」，这里量的是「引擎真的走到哪、画成什么样」。
 * 只按 ↓：← → 在分段、滑条上会改值。走到的站不在 walkFocus 量过的里面（选择器没取到的），也加进来判。返回走到的站数。
 */
async function padWalk(items: ShapeItem[], ids: Map<Element, number>, most = 80): Promise<number> {
  const seen = new Set<Element>()
  const press = () => (document.activeElement ?? document.body).dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', code: 'ArrowDown', bubbles: true, cancelable: true }))
  let last: Element | null = null
  for (let step = 0; step < most; step++) {
    press()
    await frame()
    const at = document.querySelector<HTMLElement>('[data-pad-focus]')
    if (!at || (at === last && step > 0)) break
    // The engine scrolls the stop into view, smoothly: measure once it stands still (what follows it is placed on scroll).
    for (let top = NaN, still = 0, wait = 0; still < 4 && wait < 90; wait++) { await frame(); const now = at.getBoundingClientRect().top; still = now === top ? still + 1 : 0; top = now }
    last = at
    if (seen.has(at)) continue
    seen.add(at)
    const rect = at.getBoundingClientRect(), focus = focusLook(at)
    const id = ids.get(at)
    if (id !== undefined) { items[id].focus = focus; continue }
    // 没量过的（滚进来才看得见的）：把焦点的记号拿掉一下，量它不被指着时的样子，再放回去。
    const mark = at.getAttribute('data-pad-focus')!
    at.removeAttribute('data-pad-focus')
    const bare = getComputedStyle(at), paints = paint(bare), under = cover(at, rect)
    const item: ShapeItem = { id: items.length, parent: null, name: describe(at), box: boxOf(rect), own: outline(bare, rect), pseudo: under?.shape, pseudoBoxShadow: under?.boxShadow,
      fill: paints.fill, color: paints.fill ? bare.backgroundColor : undefined, sides: paints.sides, bottomLine: paints.bottomLine, boxShadow: paints.boxShadow, lifted: false,
      roles: roles.filter(([, selector]) => at.matches(selector)).map(([role]) => role), focus,
      surface: at.closest('[data-surface]')?.getAttribute('data-surface') ?? undefined }
    at.setAttribute('data-pad-focus', mark)
    ids.set(at, items.length)
    items.push(item)
  }
  return seen.size
}
