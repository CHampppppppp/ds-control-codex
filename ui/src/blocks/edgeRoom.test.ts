// SHAPE-02: a column beside the slab's edge is straight (design.md §3.17 文字列全直), and where the edge stands between it
// and a hard block (§3.13 A.5).
import { describe, expect, it } from 'vitest'
import { clearLine, edgeGutter, splitAt } from './edgeRoom'
import { edgeX } from './slabGeometry'

const frame = { width: 1180, height: 684 }
const spec = { l: 600, r: null, at: 342 }

describe('clearLine', () => {
  for (const k of [-0.36, 0, 0.36]) {
    const edge = (y: number) => edgeX(spec, 'l', y, { l: k, r: k }, frame)
    it(`keeps a column right of the edge by 留白 over its whole height, and no further (k = ${k})`, () => {
      const start = clearLine(edge, 0, 684, 'after')
      for (let y = 0; y <= 684; y += 38) expect(start - edge(y)).toBeGreaterThanOrEqual(edgeGutter - 1e-9)
      expect(Math.min(start - edge(0), start - edge(684))).toBeCloseTo(edgeGutter)
    })
    it(`keeps a column left of the edge by 留白 (k = ${k})`, () => {
      const end = clearLine(edge, 100, 560, 'before')
      for (let y = 100; y <= 560; y += 23) expect(edge(y) - end).toBeGreaterThanOrEqual(edgeGutter - 1e-9)
    })
  }
})

describe('splitAt (§3.13 A.5 板让位)', () => {
  const page = { from: 16, to: 1264, band: 246 }
  it('keeps the hard block its wanted width first, and gives the rows what is left up to their own want', () => {
    const split = splitAt({ ...page, rowsSide: 'before', rowsWant: 320, hardWant: 480, hardMin: 320 })!
    expect(split.rows).toBe(320)
    expect(split.hard).toBeGreaterThanOrEqual(480)
    // Two straight columns: 留白, the band the edge travels, 留白 between them; the edge's middle in the middle of that.
    expect(split.apart).toBe(2 * edgeGutter + page.band)
    expect(split.rows + split.apart + split.hard).toBeCloseTo(page.to - page.from)
    expect(split.at).toBeCloseTo(page.from + split.rows + split.apart / 2)
  })
  it('lets the rows give way down to 240, then the hard block down to its minimum, then stacks', () => {
    const narrow = { from: 0, to: 960, band: 234 }
    const a = splitAt({ ...narrow, rowsSide: 'after', rowsWant: 340, hardWant: 480, hardMin: 360 })!
    expect(a.rows).toBe(240)
    expect(a.hard).toBeGreaterThanOrEqual(360)
    expect(a.at).toBeCloseTo(narrow.to - a.rows - a.apart / 2)
    expect(splitAt({ ...narrow, rowsSide: 'after', rowsWant: 340, hardWant: 480, hardMin: 480 })).toBeNull()
  })
  it('fills the rows when they want everything (the workshop\'s cards beside the bench)', () => {
    const split = splitAt({ ...page, rowsSide: 'after', rowsWant: Infinity, hardWant: 700, hardMin: 480 })!
    expect(split.hard).toBe(700)
    expect(split.rows).toBeCloseTo(page.to - page.from - 2 * edgeGutter - page.band - 700)
  })
})
