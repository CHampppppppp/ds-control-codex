// R3-01 · 杂色扫描的颜色部分（design.md §3.13 C「没有杂色」）。纯函数，测试在 node 里跑；
// 页面上的取数在 collect.ts。只给预览页和测试用，不进正式包。

/** 0–255 的 r g b，a 是 0–1。 */
export interface Rgba { r: number; g: number; b: number; a: number }

/**
 * 一个颜色算不算「主题的颜色」：
 * 1. 和某个派生色同色（不管透明度）—— 派生色本身和它的透明度变体（`color-mix(in srgb, var(--ink) 40%, transparent)`）；
 * 2. 落在两个派生色的连线上 —— 两个派生色的混合（`color-mix(in srgb, var(--ink) 8%, var(--paper))`），
 *    看上去就是一个派生色以某个透明度叠在另一个上。
 * 透明度很低的颜色读回来的 r g b 不准，容差跟着放宽。
 */
export function inPalette(color: Rgba, palette: readonly Rgba[]): boolean {
  const tol = tolerance(color.a)
  for (const p of palette) if (distance(color, p) <= tol) return true
  for (let i = 0; i < palette.length; i++) {
    for (let j = i + 1; j < palette.length; j++) if (segmentDistance(color, palette[i], palette[j]) <= tol) return true
  }
  return false
}

/** 8 位读回的误差：不透明时 3，越透明越大（预乘以后再除回来）。 */
export const tolerance = (alpha: number): number => 3 + 2 / Math.max(alpha, 0.02)

const distance = (c: Rgba, p: Rgba) => Math.hypot(c.r - p.r, c.g - p.g, c.b - p.b)

function segmentDistance(c: Rgba, p: Rgba, q: Rgba): number {
  const d = [q.r - p.r, q.g - p.g, q.b - p.b], v = [c.r - p.r, c.g - p.g, c.b - p.b]
  const length = d[0] ** 2 + d[1] ** 2 + d[2] ** 2
  if (!length) return Math.hypot(v[0], v[1], v[2])
  const t = Math.min(1, Math.max(0, (v[0] * d[0] + v[1] * d[1] + v[2] * d[2]) / length))
  return Math.hypot(v[0] - t * d[0], v[1] - t * d[1], v[2] - t * d[2])
}

/** `#rrggbb`，带透明度时 `#rrggbb/0.16`：清单里用的写法。 */
export function hex(color: Rgba): string {
  const part = (n: number) => Math.round(n).toString(16).padStart(2, '0')
  const base = `#${part(color.r)}${part(color.g)}${part(color.b)}`
  return color.a >= 0.995 ? base : `${base}/${color.a.toFixed(2)}`
}

/** 从一个算出来的值（影子、渐变、滤镜）里取出所有颜色写法。 */
export function colorTokens(value: string): string[] {
  return value.match(/(?:rgba?|hsla?|color|oklch|oklab|lab|lch|hwb)\([^()]*\)|#[0-9a-f]{3,8}\b/gi) ?? []
}
