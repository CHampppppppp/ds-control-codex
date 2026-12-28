// TB-06 (design.md §3.14.10): the focus ring on 工坊 › 主题's sample hugs what is seen of a part — the title's words, not
// the row they stand in; a wedge's own outline, not a box around it; a slanted slice's slant. These are the shapes, as SVG
// paths in the canvas's own pixels, `d` out from the part (3 of gap and half the line). Pure, so the tests can measure them.

export interface Pt { x: number; y: number }
export interface Rect { left: number; top: number; width: number; height: number }

const n = (v: number) => v.toFixed(1)
const closed = (points: readonly Pt[]) => `M${points.map(p => `${n(p.x)} ${n(p.y)}`).join('L')}Z`

/** The smallest box around `rects` (the lines of text a part shows); null when there are none. */
export function union(rects: readonly Rect[]): Rect | null {
  const seen = rects.filter(r => r.width > 0 && r.height > 0)
  if (!seen.length) return null
  const left = Math.min(...seen.map(r => r.left)), top = Math.min(...seen.map(r => r.top))
  const right = Math.max(...seen.map(r => r.left + r.width)), bottom = Math.max(...seen.map(r => r.top + r.height))
  return { left, top, width: right - left, height: bottom - top }
}

/** A box `d` bigger on every side, its corners rounded by `radius + d` (a round tag keeps its roundness). */
export function ringRect(box: Rect, d: number, radius = 0): string {
  const x = box.left - d, y = box.top - d, w = box.width + 2 * d, h = box.height + 2 * d
  const r = Math.min(radius > 0 ? radius + d : 0, w / 2, h / 2)
  if (r <= 0) return `M${n(x)} ${n(y)}H${n(x + w)}V${n(y + h)}H${n(x)}Z`
  return `M${n(x + r)} ${n(y)}H${n(x + w - r)}A${n(r)} ${n(r)} 0 0 1 ${n(x + w)} ${n(y + r)}V${n(y + h - r)}A${n(r)} ${n(r)} 0 0 1 ${n(x + w - r)} ${n(y + h)}`
    + `H${n(x + r)}A${n(r)} ${n(r)} 0 0 1 ${n(x)} ${n(y + h - r)}V${n(y + r)}A${n(r)} ${n(r)} 0 0 1 ${n(x + r)} ${n(y)}Z`
}

/** A circle `d` out from a round thing. */
export function ringCircle(box: Rect, d: number): string {
  const r = Math.min(box.width, box.height) / 2 + d, cx = box.left + box.width / 2, cy = box.top + box.height / 2
  return `M${n(cx - r)} ${n(cy)}A${n(r)} ${n(r)} 0 1 0 ${n(cx + r)} ${n(cy)}A${n(r)} ${n(r)} 0 1 0 ${n(cx - r)} ${n(cy)}Z`
}

/** A convex polygon with every side moved `d` outwards (its corners where the moved sides meet). */
export function growPolygon(points: readonly Pt[], d: number): Pt[] {
  const k = points.length
  if (k < 3) return [...points]
  let area = 0
  for (let i = 0; i < k; i++) { const a = points[i], b = points[(i + 1) % k]; area += a.x * b.y - b.x * a.y }
  const turn = area > 0 ? 1 : -1
  // Each side as a point on it, moved out, and its direction.
  const sides = points.map((a, i) => {
    const b = points[(i + 1) % k], dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1
    const out = { x: (dy / len) * turn, y: (-dx / len) * turn }
    return { p: { x: a.x + out.x * d, y: a.y + out.y * d }, v: { x: dx / len, y: dy / len } }
  })
  return sides.map((side, i) => {
    const prev = sides[(i - 1 + k) % k]
    const cross = prev.v.x * side.v.y - prev.v.y * side.v.x
    if (Math.abs(cross) < 1e-9) return side.p
    const t = ((side.p.x - prev.p.x) * side.v.y - (side.p.y - prev.p.y) * side.v.x) / cross
    return { x: prev.p.x + prev.v.x * t, y: prev.p.y + prev.v.y * t }
  })
}
export const ringPolygon = (points: readonly Pt[], d: number) => closed(growPolygon(points, d))

/** A thin straight thing (the leader line): a band `d` out on each side and past each end. */
export function ringSegment(a: Pt, b: Pt, d: number): string {
  const len = Math.hypot(b.x - a.x, b.y - a.y) || 1, u = { x: (b.x - a.x) / len, y: (b.y - a.y) / len }
  const s = { x: a.x - u.x * d, y: a.y - u.y * d }, e = { x: b.x + u.x * d, y: b.y + u.y * d }, o = { x: -u.y * d, y: u.x * d }
  return closed([{ x: s.x + o.x, y: s.y + o.y }, { x: e.x + o.x, y: e.y + o.y }, { x: e.x - o.x, y: e.y - o.y }, { x: s.x - o.x, y: s.y - o.y }])
}

/**
 * A computed `clip-path: polygon(…)` (Chrome gives each coordinate as `12px`, `100%` or `calc(100% - 12px)`) as points in a
 * box `width` × `height`, its pixels times `scale` (the sample is laid out larger and scaled down). Null when it is no polygon.
 */
export function clipPoints(clip: string, width: number, height: number, scale = 1): Pt[] | null {
  const inner = clip.trim().match(/^polygon\((.*)\)$/)?.[1]
  if (!inner) return null
  const length = (text: string, size: number): number | null => {
    const t = text.trim()
    const calc = t.match(/^calc\((.*)\)$/)
    if (calc) {
      const terms = calc[1].match(/[+-]?\s*[\d.]+(?:px|%)/g)
      return terms ? terms.reduce((sum, term) => sum + (length(term.replace(/\s+/g, ''), size) ?? 0), 0) : null
    }
    const v = t.match(/^([+-]?[\d.]+)(px|%)?$/)
    if (!v) return null
    return v[2] === '%' ? (Number(v[1]) / 100) * size : Number(v[1]) * scale
  }
  const points: Pt[] = []
  for (const pair of inner.replace(/^(nonzero|evenodd)\s*,/, '').split(/,(?![^(]*\))/)) {
    const [x, y] = pair.trim().split(/\s+(?![^(]*\))/)
    const px = length(x ?? '', width), py = length(y ?? '', height)
    if (px === null || py === null) return null
    points.push({ x: px, y: py })
  }
  return points.length >= 3 ? points : null
}
