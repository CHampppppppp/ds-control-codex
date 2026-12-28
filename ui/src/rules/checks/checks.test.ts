// R3-01: the pure parts of the edge check and the stray-colour scan. The page side runs in a browser (npm run checks).
import { describe, expect, it } from 'vitest'
import { gapTo, judge, marginFor, sideEdges } from './geometry'
import { colorTokens, hex, inPalette } from './palette'

describe('切线检查的几何', () => {
  // A slab leaning right: left edge from (400, -40) to (300, 640), right edge outside the frame.
  const edges = sideEdges([400, -40, 1240, -40, 1240, 640, 300, 640])
  it('keeps the side edges, drops the top and bottom', () => {
    expect(edges).toHaveLength(2)
    expect(edges.find(edge => edge.side === 'l')).toMatchObject({ a: { x: 400, y: -40 }, b: { x: 300, y: 640 } })
  })
  const left = edges.find(edge => edge.side === 'l')!
  it('measures across, at the nearer of the box\'s top and bottom', () => {
    // At y 300 the edge is at 400 − 100·340/680 = 350; at y 320 it is 347.06.
    expect(gapTo({ left: 100, top: 300, right: 300, bottom: 320 }, left)).toBeCloseTo(47.06, 1)
    expect(gapTo({ left: 380, top: 300, right: 500, bottom: 320 }, left)).toBeCloseTo(30, 1)
  })
  it('reports a box across the edge, and one closer than the margin − 1', () => {
    expect(judge({ left: 330, top: 300, right: 370, bottom: 320 }, edges, 24)).toEqual([expect.objectContaining({ edge: 'l', kind: 'cross' })])
    expect(judge({ left: 100, top: 300, right: 330, bottom: 320 }, edges, 24)).toEqual([expect.objectContaining({ edge: 'l', kind: 'near', gap: 17 })])
    expect(judge({ left: 100, top: 300, right: 320, bottom: 320 }, edges, 24)).toEqual([])
  })
  it('margin is 24, 16 in a narrow window', () => { expect([marginFor(1180), marginFor(960)]).toEqual([24, 16]) })
})

describe('杂色扫描的颜色', () => {
  const paper = { r: 255, g: 255, b: 255, a: 1 }, ink = { r: 20, g: 24, b: 40, a: 1 }, slab = { r: 230, g: 60, b: 40, a: 1 }
  const palette = [paper, ink, slab]
  it('lets a derived colour, its alpha variants and mixes of two through', () => {
    expect(inPalette(ink, palette)).toBe(true)
    expect(inPalette({ ...slab, a: 0.16 }, palette)).toBe(true)
    // color-mix(in srgb, var(--ink) 8%, var(--paper))
    expect(inPalette({ r: 236, g: 237, b: 238, a: 1 }, palette)).toBe(true)
  })
  it('reports a colour from nowhere (the system blue of a switch)', () => {
    expect(inPalette({ r: 73, g: 126, b: 247, a: 1 }, palette)).toBe(false)
  })
  it('writes colours for the list and finds them in shadows', () => {
    expect(hex({ r: 73, g: 126, b: 247, a: 1 })).toBe('#497ef7')
    expect(hex({ r: 0, g: 0, b: 0, a: 0.25 })).toBe('#000000/0.25')
    expect(colorTokens('rgba(0, 0, 0, 0.1) 0px 1px 2px 0px, color(srgb 0.1 0.2 0.3 / 0.5) 0px 4px 8px')).toEqual(['rgba(0, 0, 0, 0.1)', 'color(srgb 0.1 0.2 0.3 / 0.5)'])
  })
})

