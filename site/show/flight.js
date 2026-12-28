// 两段特别的飞法。舞台按它画手柄，tide.mjs 按它推开那些图形：两边用同一条路，撞上的地方才对得上。
import { lerp, part, both, out, inn, track, blend, ring } from './kit.js'
/** 一段路的时间表：[秒, 走到几成]，中间接成一条光滑的曲线 */
export const curve = (table, t) => {
  let i = 0; while (i < table.length - 2 && t > table[i + 1][0]) i++
  const [t0, v0] = table[i], [t1, v1] = table[i + 1], slope = k => k <= 0 || k >= table.length - 1 ? 0 : (table[k + 1][1] - table[k - 1][1]) / (table[k + 1][0] - table[k - 1][0])
  const h = t1 - t0, s = Math.min(1, Math.max(0, (t - t0) / h)), a = slope(i) * h, b = slope(i + 1) * h
  return v0 * (1 + 2 * s) * (1 - s) ** 2 + a * s * (1 - s) ** 2 + v1 * s * s * (3 - 2 * s) + b * s * s * (s - 1)
}
/** 反过来：走到几成，是第几秒。网页滚到哪，那些图形就演到哪 */
export const when = (table, g) => { let a = 0, b = table.at(-1)[0]; if (g >= 1) return b; for (let i = 0; i < 24; i++) { const m = (a + b) / 2; if (curve(table, m) < g) a = m; else b = m } return (a + b) / 2 }

/** Free Dive 的入水：蹲一下，跳起来翻两圈半，头朝下笔直扎进去，水下再慢慢转正。t 秒 */
export const DIVE = [[0, 0], [0.55, 0.02], [0.95, 0.14], [1.22, 0.5], [1.5, 0.78], [2.4, 1]], SURFACE = 0.32 // 水面在下一节顶上面几屏
export function plunge(t, from, to, { tall, vh }) {
  const crouch = both(part(t, 0, 0.16)), up = part(t, 0.16, 0.92), fall = part(t, 0.92, 1.3), turn = part(t, 1.45, 2.3), x = tall ? 0 : lerp(from.x, 60, 0.55), top = -vh * (tall ? 0.24 : 0.3), low = vh * 0.02
  let y = from.y + crouch * 34; if (up > 0) y = lerp(from.y + 34, top, 1 - (1 - up) ** 2); if (fall > 0) y = lerp(top, low, fall * fall)
  const w = lerp(from.w, tall ? 640 : 560, both(up)), spin = up < 1 ? -Math.PI * 2 * 2.5 * (up * 0.35 + 0.65 * both(up)) : -Math.PI * 5 // 两圈半，正好头朝下
  let P = { x: lerp(from.x, x, both(up)), y, z: 0, w, r: [lerp(from.r[0], 0, both(up)) + spin, lerp(from.r[1], 0, both(up)), lerp(from.r[2], 0, up)] }
  P.r[2] += Math.sin(Math.max(0, t - 1.3) * 9) * 0.1 * (1 - part(t, 1.3, 2.2))
  if (turn > 0) { const e = both(turn), end = { ...to, r: [to.r[0] - Math.PI * 6, to.r[1], to.r[2]] }; P = blend(P, end, e) }
  return P
}
/** 潮水冲过来：手柄被浪头托起来，在浪尖上翻一圈，浪过去了落到下一节的位置 */
export const SURGE = [[0, 0], [0.45, 0.08], [0.85, 0.38], [1.2, 0.72], [1.9, 1]]
export function surf(t, from, to, { tall, vh, vw }) {
  const full = { ...to, r: [to.r[0], to.r[1] + Math.PI * 2, to.r[2]] }
  return track([[0, from], [0.35, { ...from, x: from.x + 10, y: from.y + 14, r: [from.r[0] + 0.1, from.r[1] + 0.25, from.r[2] - 0.12] }], [0.8, { x: tall ? 60 : vw * 0.2, y: -vh * (tall ? 0.16 : 0.2), z: 240, w: tall ? 700 : 640, r: [0.9, from.r[1] + 2.2, 0.35] }], [1.2, { x: tall ? 30 : vw * 0.26, y: -vh * 0.12, z: 300, w: tall ? 700 : 660, r: [0.2, from.r[1] + 4.6, -0.2] }], [1.9, full]], t)
}
