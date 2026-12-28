// TB-06 (design.md §3.14.10): the focus ring hugs what is seen of a part, about 3 out (and its line of 2) everywhere.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { clipPoints, growPolygon, ringRect, ringSegment, union } from './canvasRing'

/** The box a path's numbers span (good enough for paths of straight lines and quarter arcs on a box). */
const spanOf = (d: string) => {
  const xs: number[] = [], ys: number[] = []
  for (const [, x, y] of d.matchAll(/([-\d.]+) ([-\d.]+)/g)) { xs.push(Number(x)); ys.push(Number(y)) }
  return { width: Math.max(...xs) - Math.min(...xs), height: Math.max(...ys) - Math.min(...ys) }
}

describe('样章的焦点框', () => {
  it('标题框只框字：宽不超过字宽 + 2 ×（离 3 + 线 2）', () => {
    // The title's two lines of text, in a row 480 wide: the ring goes by the words, not the row.
    const words = union([{ left: 520, top: 10, width: 230, height: 44 }, { left: 520, top: 58, width: 168, height: 18 }])!
    expect(words).toEqual({ left: 520, top: 10, width: 230, height: 66 })
    const ring = spanOf(ringRect(words, 4))
    expect(ring.width).toBeLessThanOrEqual(230 + 2 * (3 + 2))
    expect(ring.height).toBeLessThanOrEqual(66 + 2 * (3 + 2))
  })

  it('斜片的框跟着斜：每条边平行外移，离边处处一样', () => {
    // A slice slanted 11 px over its height of 44 (a lit row), as Chrome gives its clip-path.
    const slice = clipPoints('polygon(11px 0px, 100% 0px, calc(100% - 11px) 100%, 0px 100%)', 400, 44)!
    expect(slice).toEqual([{ x: 11, y: 0 }, { x: 400, y: 0 }, { x: 389, y: 44 }, { x: 0, y: 44 }])
    const ring = growPolygon(slice, 4)
    for (let i = 0; i < 4; i++) {
      const [a, b] = [slice[i], slice[(i + 1) % 4]], [c, e] = [ring[i], ring[(i + 1) % 4]]
      // Parallel …
      expect(Math.atan2(e.y - c.y, e.x - c.x)).toBeCloseTo(Math.atan2(b.y - a.y, b.x - a.x), 6)
      // … and 4 out.
      const len = Math.hypot(b.x - a.x, b.y - a.y)
      expect(Math.abs((c.x - a.x) * (b.y - a.y) - (c.y - a.y) * (b.x - a.x)) / len).toBeCloseTo(4, 6)
    }
  })

  it('样章缩放时，斜片的像素跟着缩', () => {
    expect(clipPoints('polygon(10px 0px, 100% 0px, calc(100% - 10px) 100%, 0px 100%)', 200, 30, 0.5)![0]).toEqual({ x: 5, y: 0 })
    expect(clipPoints('inset(50%)', 10, 10)).toBeNull()
  })

  it('细线（指向线）是贴着它的一条带子', () => {
    const span = spanOf(ringSegment({ x: 0, y: 0 }, { x: 100, y: 0 }, 4))
    expect(span).toEqual({ width: 108, height: 8 })
  })

  it('同色件不加任何记号：取色处没有角标', () => {
    const css = readFileSync(join(__dirname, 'themeCanvas.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '')
    expect(css).not.toMatch(/data-lit/)
    expect(css).not.toMatch(/\.b-canvas-spot[^{]*::(before|after)/)
  })
})
