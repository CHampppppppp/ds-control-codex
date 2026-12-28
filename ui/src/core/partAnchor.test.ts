import { describe, expect, it } from 'vitest'
import { BoxGeometry, Matrix4, Vector3, type BufferGeometry } from 'three'
import { partAnchorPoint } from './partAnchor'

const triangles = (geometry: BufferGeometry) => geometry.toNonIndexed().getAttribute('position').array
const at = (x: number, y: number, z: number) => new Matrix4().makeTranslation(x, y, z)

describe('partAnchorPoint', () => {
  it('ends on the cap of a button, not in the middle of its stem', () => {
    // A cap 2 × 2 with a long stem sunk behind it: the solid's middle is 4.5 deep in the shell.
    const found = partAnchorPoint([{ positions: triangles(new BoxGeometry(2, 2, 10)), matrix: at(3, 1, -5) }], new Vector3(0, 0, 1))!
    expect(found.point.toArray().map(v => +v.toFixed(6))).toEqual([0, 0, 5])   // the mesh's own space: its front face
  })
  it('takes the top layer of a stick: the cap, not the ball under it', () => {
    const cap = { positions: triangles(new BoxGeometry(2, 2, 1)), matrix: at(0.4, 0, 6) }
    const ball = { positions: triangles(new BoxGeometry(6, 6, 3)), matrix: at(0, 0, 0) }
    const found = partAnchorPoint([ball, cap], new Vector3(0, 0, 1))!
    expect(found.source).toBe(1)
    expect(found.point.clone().applyMatrix4(cap.matrix).toArray().map(v => +v.toFixed(6))).toEqual([0.4, 0, 6.5])
  })
  it('finds the outward face from a leaning viewer', () => {
    const found = partAnchorPoint([{ positions: triangles(new BoxGeometry(2, 2, 10)), matrix: at(0, 0, 0) }], new Vector3(0, 0.42, 0.9).normalize())!
    expect(found.point.toArray().map(v => +v.toFixed(6))).toEqual([0, 0, 5])
  })
  it('is null for a part that shows the viewer nothing', () => {
    expect(partAnchorPoint([], new Vector3(0, 0, 1))).toBeNull()
  })
})
