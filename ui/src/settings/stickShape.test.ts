// ST-14: the stick trial shows what the App does with a push. Tests/Fixtures/stick-shape-cases.json holds the cases;
// InputCurveTests (Swift) checks `Desktop.shaped` against the same file, so the page and the App cannot drift apart.
// UPDATE_STICK_FIXTURE=1 rewrites the expected outputs from `shaped` (then the Swift test must still pass).
import { describe, expect, it } from 'vitest'
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { repo } from '../rules/scan'
import { cursorStickSide, rings, shapeOf, shaped, type StickShape } from './stickShape'

const fixture = join(repo, 'Tests/Fixtures/stick-shape-cases.json')
interface Case { name: string; shape: StickShape; x: number; y: number; out: [number, number] }

const shipped: StickShape = { dead: 0.1, outer: 0, axis: 0, exponent: 2 }
const inputs: Omit<Case, 'out'>[] = [
  { name: 'centre', shape: shipped, x: 0, y: 0 },
  { name: 'inside the dead zone', shape: shipped, x: 0.06, y: 0.05 },
  { name: 'on the dead zone (axis)', shape: shipped, x: 0.1, y: 0 },
  { name: 'on the dead zone (diagonal)', shape: shipped, x: 0.06, y: 0.08 },
  { name: 'just past the dead zone', shape: shipped, x: 0, y: -0.101 },
  { name: 'half way', shape: shipped, x: 0.3, y: 0.4 },
  { name: 'full right', shape: shipped, x: 1, y: 0 },
  { name: 'full left', shape: shipped, x: -1, y: 0 },
  { name: 'corner past the circle', shape: shipped, x: 1, y: 1 },
  { name: 'corner, negative', shape: shipped, x: -0.9, y: -0.9 },
  { name: 'linear', shape: { ...shipped, exponent: 1 }, x: 0.55, y: 0 },
  { name: 'curve 1.5', shape: { ...shipped, exponent: 1.5 }, x: 0.4, y: 0.3 },
  { name: 'curve 3', shape: { ...shipped, exponent: 3 }, x: -0.5, y: 0.5 },
  { name: 'outer ring reached', shape: { ...shipped, outer: 0.15 }, x: 0.85, y: 0 },
  { name: 'inside the outer ring', shape: { ...shipped, outer: 0.15 }, x: 0.6, y: -0.2 },
  { name: 'past the outer ring', shape: { ...shipped, outer: 0.15 }, x: 0.7, y: 0.6 },
  { name: 'axis drop keeps a straight push straight', shape: { ...shipped, axis: 0.2 }, x: 0.9, y: 0.1 },
  { name: 'axis drop, vertical', shape: { ...shipped, axis: 0.2 }, x: -0.05, y: -0.7 },
  { name: 'axis drop, diagonal kept', shape: { ...shipped, axis: 0.2 }, x: 0.5, y: 0.5 },
  { name: 'axis at its largest', shape: { ...shipped, axis: 0.5 }, x: 0.4, y: 0.25 },
  { name: 'largest dead zone', shape: { ...shipped, dead: 0.9 }, x: 0.95, y: 0 },
  { name: 'dead + outer at the limit', shape: { dead: 0.5, outer: 0.45, axis: 0, exponent: 2 }, x: 0.52, y: 0 },
  { name: 'everything at once', shape: { dead: 0.2, outer: 0.1, axis: 0.3, exponent: 1.5 }, x: -0.35, y: 0.6 },
]
const cases = (): Case[] => inputs.map(input => {
  const { x, y } = shaped(input.x, input.y, input.shape)
  return { ...input, out: [x, y] }
})

describe('the stick trial computes what the App does (Desktop.shaped)', () => {
  it('matches Tests/Fixtures/stick-shape-cases.json, which Swift checks too', () => {
    const now = cases()
    if (process.env.UPDATE_STICK_FIXTURE) writeFileSync(fixture, `${JSON.stringify(now, null, 1)}\n`)
    const kept = JSON.parse(readFileSync(fixture, 'utf8')) as Case[]
    expect(kept.map(entry => entry.name)).toEqual(now.map(entry => entry.name))
    for (const entry of kept) {
      const got = shaped(entry.x, entry.y, entry.shape)
      expect(got.x, entry.name).toBeCloseTo(entry.out[0], 6)
      expect(got.y, entry.name).toBeCloseTo(entry.out[1], 6)
    }
  })

  it('is still at the centre and on the edge of the dead zone, full at the rim, and never more', () => {
    expect(shaped(0, 0, shipped)).toEqual({ x: 0, y: 0 })
    expect(shaped(0.1, 0, shipped)).toEqual({ x: 0, y: 0 })
    expect(shaped(0.1001, 0, shipped).x).toBeGreaterThan(0)
    expect(shaped(1, 0, shipped).x).toBeCloseTo(1, 6)
    expect(Math.hypot(shaped(1, 1, shipped).x, shaped(1, 1, shipped).y)).toBeCloseTo(1, 6)
    const ring = shaped(0.85, 0.01, { ...shipped, outer: 0.15 })
    expect(Math.hypot(ring.x, ring.y)).toBeCloseTo(1, 6)
    expect(shaped(0.9, 0.1, { ...shipped, axis: 0.2 }).y).toBe(0)
  })

  it('reads the shape and the stick roles from the configuration as the App does', () => {
    expect(shapeOf({}, 'cursor')).toEqual(shipped)
    expect(shapeOf({ cursorDeadzone: 0.2, cursorOuterDeadzone: 0.1, cursorAxisDeadzone: 0.05, cursorCurve: 1.5 }, 'cursor'))
      .toEqual({ dead: 0.2, outer: 0.1, axis: 0.05, exponent: 1.5 })
    expect(cursorStickSide({})).toBe('left')
    expect(cursorStickSide({ swapSticks: true })).toBe('right')
    expect(cursorStickSide({ cursorStick: false, swapSticks: true })).toBeNull()
    expect(rings({ ...shipped, outer: 0.15 })).toEqual({ inner: 0.1, outer: 0.85 })
  })
})
