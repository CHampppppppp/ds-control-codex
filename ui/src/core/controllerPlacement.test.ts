import { describe, expect, it } from 'vitest'
import { edgeX, mockFrame, mockSlabs, slabGeometry } from '../blocks/slabGeometry'
import { lean } from '../theme'
import { controllerBox, SCENE_ASPECT, SLAB_MARGIN, type SceneAnchors } from './controllerPlacement'

const angles = [-20, -12, 0, 12, 20]

describe('the controller on the keys slab (TASTE-304)', () => {
  it('stands inside the slab, clear of both edges, at every lean', () => {
    for (const angle of angles) {
      const slant = lean(angle), box = controllerBox(slabGeometry(mockSlabs.keys, slant, mockFrame))
      for (const y of [box.top, box.top + box.height]) {
        const l = edgeX(mockSlabs.keys, 'l', y, slant, mockFrame), r = edgeX(mockSlabs.keys, 'r', y, slant, mockFrame)
        expect(box.left, `${angle}° left at ${y}`).toBeGreaterThanOrEqual(l + SLAB_MARGIN - 1e-9)
        expect(box.left + box.width, `${angle}° right at ${y}`).toBeLessThanOrEqual(r - SLAB_MARGIN + 1e-9)
      }
    }
  })
  it("keeps the scene's shape, and is the mock's picture when upright: 520 wide, centred on the slab at the pivot", () => {
    const box = controllerBox(slabGeometry(mockSlabs.keys, lean(0), mockFrame))
    expect(box.width).toBeCloseTo(520)
    expect(box.width / box.height).toBeCloseTo(SCENE_ASPECT)
    expect(box.left + box.width / 2).toBeCloseTo((mockSlabs.keys.l + mockSlabs.keys.r) / 2)
    expect(box.top + box.height / 2).toBeCloseTo(mockSlabs.keys.at)
  })
  it('does not move sideways when the lean changes, only shrinks when it must', () => {
    const centres = angles.map(angle => { const b = controllerBox(slabGeometry(mockSlabs.keys, lean(angle), mockFrame)); return b.left + b.width / 2 })
    for (const centre of centres) expect(centre).toBeCloseTo(centres[0])
    const upright = controllerBox(slabGeometry(mockSlabs.keys, lean(0), mockFrame)).width
    expect(controllerBox(slabGeometry(mockSlabs.keys, lean(20), mockFrame)).width).toBeLessThanOrEqual(upright)
  })
})

describe('the labels’ anchor on the scene', () => {
  it('moves a part from the scene’s pixels to the page, and is null when the part is not seen or the scene is gone', async () => {
    const { pageAnchor } = await import('./controllerPlacement')
    const box = { left: 330, top: 113, width: 520, height: 353 }
    const project: { current: SceneAnchors | null } = { current: input => input === 'buttonA' ? { x: 400, y: 120, r: 14 } : null }
    expect(pageAnchor(box, project, 'buttonA')()).toEqual({ x: 730, y: 233, r: 14 })
    expect(pageAnchor(box, project, 'buttonY')()).toBeNull()
    project.current = null
    expect(pageAnchor(box, project, 'buttonA')()).toBeNull()
  })
})
