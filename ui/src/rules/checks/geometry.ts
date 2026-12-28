// R3-01 · 切线检查的几何部分（design.md §3.13 A「整个在区域里」）。纯函数，测试在 node 里跑；
// 页面上的取数在 collect.ts。只给预览页和测试用，不进正式包。

export interface Point { x: number; y: number }
export interface Box { left: number; top: number; right: number; bottom: number }
/** 板的一条边：从上到下的一段（页面坐标）。`side` 是板在这条边的哪一侧：'l' 是板的左边（板在它右边）。 */
export interface Edge { a: Point; b: Point; side: 'l' | 'r' }

/**
 * 板的多边形 → 它的侧边（不是上下两条）。板的上下沿伸出页面区外（SLAB_OVERHANG），只有两条侧边会碰到内容；
 * 斜度 0° 时侧边是竖的，也照样算。
 */
export function sideEdges(points: readonly number[]): Edge[] {
  const corners: Point[] = []
  for (let i = 0; i + 1 < points.length; i += 2) corners.push({ x: points[i], y: points[i + 1] })
  if (corners.length < 3) return []
  const cx = corners.reduce((sum, p) => sum + p.x, 0) / corners.length
  const edges: Edge[] = []
  corners.forEach((p, i) => {
    const q = corners[(i + 1) % corners.length]
    if (Math.abs(q.y - p.y) <= Math.abs(q.x - p.x)) return            // 上沿、下沿
    const [a, b] = p.y <= q.y ? [p, q] : [q, p]
    edges.push({ a, b, side: (a.x + b.x) / 2 < cx ? 'l' : 'r' })
  })
  return edges
}

/** 边在高度 y 处的横坐标（沿边延长）。 */
export const edgeX = (edge: Edge, y: number): number =>
  edge.a.x + (edge.b.x - edge.a.x) * ((y - edge.a.y) / (edge.b.y - edge.a.y))

/**
 * 一个外框对一条边：带符号的横向距离（design.md §3.13 A2 的量法：边在这一框上沿和下沿两处里更近的那处）。
 * 正数：整个框在边的一侧，离边这么远；负数或 0：四个角不在同一侧（压线），数是压进去的深度。
 */
export function gapTo(box: Box, edge: Edge): number {
  const xs = [edgeX(edge, box.top), edgeX(edge, box.bottom)]
  const leftOf = Math.min(...xs) - box.right       // 框整个在边左边时为正
  const rightOf = box.left - Math.max(...xs)       // 框整个在边右边时为正
  if (leftOf > 0) return leftOf
  if (rightOf > 0) return rightOf
  return Math.max(leftOf, rightOf)
}

export interface EdgeFinding { edge: 'l' | 'r'; gap: number; kind: 'cross' | 'near' }

/** 外框对板的每条侧边：压线（gap ≤ 0）或离边不到 `margin − 1`（near）的，报出来。只看和边在同一高度范围里的框。 */
export function judge(box: Box, edges: readonly Edge[], margin: number): EdgeFinding[] {
  const out: EdgeFinding[] = []
  for (const edge of edges) {
    if (box.bottom <= edge.a.y || box.top >= edge.b.y) continue
    const gap = gapTo(box, edge)
    if (gap <= 0) out.push({ edge: edge.side, gap: Math.round(gap), kind: 'cross' })
    else if (gap < margin - 1) out.push({ edge: edge.side, gap: Math.round(gap), kind: 'near' })
  }
  return out
}

/** 留白（design.md §3.13 A1）：24px，窄窗口 16px。窄窗口的线跟页签变窄的同一条（windowLayout 的 narrowTabs，宽 < 1100）。 */
export const marginFor = (windowWidth: number): number => windowWidth < 1100 ? 16 : 24

/** 两个框的交（没有交时 null）。 */
export function intersect(a: Box, b: Box): Box | null {
  const box = { left: Math.max(a.left, b.left), top: Math.max(a.top, b.top), right: Math.min(a.right, b.right), bottom: Math.min(a.bottom, b.bottom) }
  return box.right - box.left > 0.5 && box.bottom - box.top > 0.5 ? box : null
}
