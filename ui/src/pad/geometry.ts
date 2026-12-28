// 规范 5.2：往某个方向，找在那一边、离得最近的控件；偏离这条线的距离算三倍，避免斜着跳。
// 另外：同一行（往上下走时是同一列）里有控件就先选它们，再考虑斜着的。
import type { PadDirection } from './protocol'

export interface Box { left: number; top: number; width: number; height: number }
const right = (box: Box) => box.left + box.width
const bottom = (box: Box) => box.top + box.height
const centreX = (box: Box) => box.left + box.width / 2
const centreY = (box: Box) => box.top + box.height / 2
/** The box that holds all of these. */
export const around = (boxes: readonly Box[]): Box => {
  const left = Math.min(...boxes.map(box => box.left)), top = Math.min(...boxes.map(box => box.top))
  return { left, top, width: Math.max(...boxes.map(right)) - left, height: Math.max(...boxes.map(bottom)) - top }
}
export interface Candidate<T> { item: T; box: Box }
/** Some of the one is in the other (more than a hair's breadth). */
export const meets = (one: Box, other: Box) => right(one) > other.left + 1 && one.left < right(other) - 1 && bottom(one) > other.top + 1 && one.top < bottom(other) - 1
/** Some of `box` is past the edge of `area` on that side. */
export const passes = (box: Box, area: Box, direction: PadDirection) => direction === 'down' ? bottom(box) > bottom(area) + 1 : direction === 'up' ? box.top < area.top - 1
  : direction === 'right' ? right(box) > right(area) + 1 : box.left < area.left - 1
/** What is left on the near side of `box`, for one coming from the other side in `direction`: its edge is where `box` starts. */
export const upTo = (box: Box, direction: PadDirection): Box => direction === 'down' ? { ...box, height: 0 } : direction === 'up' ? { ...box, top: bottom(box), height: 0 }
  : direction === 'right' ? { ...box, width: 0 } : { ...box, left: right(box), width: 0 }
/** `inner` 整个在 `outer` 里面。 */
const inside = (inner: Box, outer: Box) => inner.left >= outer.left && inner.top >= outer.top && right(inner) <= right(outer) && bottom(inner) <= bottom(outer) && (inner.width < outer.width || inner.height < outer.height)

/** 在 `direction` 那一边、分数最低的一个；没有就是 null（碰壁）。
 *  `accept`：贵的检查（例如算样式）只对排第一的问；不收就去掉它再找。结果和先筛再找一样（排序是全序：同一行优先、分数、先后）。 */
export function nearest<T>(from: Box, direction: PadDirection, candidates: readonly { item: T; box: Box }[], accept?: (item: T) => boolean): T | null {
  return firstAccepted(candidates, accept, rest => nearestOf(from, direction, rest))
}

/** 反复找最好的那个，直到 `accept` 收下（没有 `accept` 就是第一个）。 */
function firstAccepted<T>(candidates: readonly { item: T; box: Box }[], accept: ((item: T) => boolean) | undefined, best: (rest: readonly { item: T; box: Box }[]) => T | null): T | null {
  let rest = candidates
  for (;;) {
    const item = best(rest)
    if (item === null || !accept || accept(item)) return item
    rest = rest.filter(candidate => candidate.item !== item)
  }
}

function nearestOf<T>(from: Box, direction: PadDirection, candidates: readonly { item: T; box: Box }[]): T | null {
  const vertical = direction === 'up' || direction === 'down'
  let best: T | null = null, bestScore = Infinity, bestInLine = false
  for (const { item, box } of candidates) {
    // 中心必须在那一边：往下找时，候选的中心要比当前的中心低。
    const beyond = direction === 'down' ? centreY(box) > centreY(from) + 1
      : direction === 'up' ? centreY(box) < centreY(from) - 1
      : direction === 'right' ? centreX(box) > centreX(from) + 1
      : centreX(box) < centreX(from) - 1
    if (!beyond) continue
    const ahead = direction === 'down' ? box.top - bottom(from) : direction === 'up' ? from.top - bottom(box)
      : direction === 'right' ? box.left - right(from) : from.left - right(box)
    // 和当前控件重叠了一大半的（例如同一行里更高的一格）不算「在那一边」；
    // 但叠在上面的控件（3D 手柄上的「手柄外观」）和它底下的整块，互相要走得到。
    const nested = inside(from, box) || inside(box, from)
    if (!nested && ahead < -(vertical ? from.height : from.width) / 2) continue
    const gap = vertical ? Math.max(0, box.left - right(from), from.left - right(box)) : Math.max(0, box.top - bottom(from), from.top - bottom(box))
    // 同一行（同一列）里的优先：只要那一边同一行里还有控件，就不跳到斜上斜下去。
    // 错开不到半个控件高（宽）也算同一行（3D 手柄上的 □ 比 ✕ 高一点点）。
    const inLine = gap < Math.min(vertical ? from.width : from.height, vertical ? box.width : box.height) / 2
    const score = Math.max(0, ahead) + gap * 3
    if ((inLine && !bestInLine) || (inLine === bestInLine && score < bestScore)) { bestScore = score; best = item; bestInLine = inLine }
  }
  return best
}

/** 离一个点最近的（焦点滚出屏幕后，下一次从屏幕上离原位置最近的控件开始，5.6）。 */
export function closestTo<T>(x: number, y: number, candidates: readonly { item: T; box: Box }[], accept?: (item: T) => boolean): T | null {
  return firstAccepted(candidates, accept, rest => closestOf(x, y, rest))
}

function closestOf<T>(x: number, y: number, candidates: readonly { item: T; box: Box }[]): T | null {
  let best: T | null = null, bestDistance = Infinity
  for (const { item, box } of candidates) {
    const dx = Math.max(0, box.left - x, x - right(box)), dy = Math.max(0, box.top - y, y - bottom(box))
    const distance = dx * dx + dy * dy
    if (distance < bestDistance) { bestDistance = distance; best = item }
  }
  return best
}

/** 声像：控件在窗口里的横向位置，最左 -1、最右 +1，保留一位小数（第 6 节）。 */
export function panAt(box: Box, width: number): number {
  if (width <= 0) return 0
  const pan = Math.round(((centreX(box) / width) * 2 - 1) * 10) / 10
  return Math.max(-1, Math.min(1, pan)) || 0
}

/** 碰壁的声像：左 -0.6、右 +0.6、上下 0。 */
export const wallPan = (direction: PadDirection) => direction === 'left' ? -0.6 : direction === 'right' ? 0.6 : 0
