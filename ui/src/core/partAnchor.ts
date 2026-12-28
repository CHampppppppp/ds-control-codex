// REFIT · 指向线的落点. A key label's line ends on the part it names, and the part is a solid: a cap the player sees and
// a stem sunk in the shell. The middle of the whole solid is inside the shell, so its picture on the screen slides off
// the cap as soon as the model leans (the first version missed by a dozen pixels). The end of the line is instead one
// fixed point ON the part: the centre of the surface it shows the viewer when the controller rests. It is found once,
// from the part's own triangles, and kept in the part's own space, so it turns, sinks and tilts with the part; a frame
// only has to project it.
import { Matrix4, Vector3 } from 'three'

/** One mesh of a part: its triangles (three vertices each, nine numbers), and where the mesh stands in the model. */
export interface AnchorSource { positions: ArrayLike<number>; matrix: Matrix4 }
/** The point, in the space of `sources[source]` (so it follows that mesh). */
export interface PartAnchorPoint { point: Vector3; source: number }

/** A triangle faces a direction when its normal is within 60° of it. */
const FACING = 0.5
/** Two layers of a part (a stick's cap over its ball) are apart by at least this share of the part's depth. */
const LAYER_GAP = 0.12

/**
 * The centre of the surface the part shows a viewer standing towards `toViewer` (the model's space, as it rests).
 *   1. The part's outward direction: the area-weighted normal of the triangles that face the viewer.
 *   2. Of the triangles facing that way, the top layer along it (what lies under a gap is the inside of the part).
 *   3. The middle of that layer's outline, at its mean height.
 * Null for a part with no triangle facing the viewer.
 */
export function partAnchorPoint(sources: readonly AnchorSource[], toViewer: Vector3): PartAnchorPoint | null {
  interface Face { a: Vector3; b: Vector3; c: Vector3; normal: Vector3; area: number; source: number }
  const faces: Face[] = [], edge1 = new Vector3(), edge2 = new Vector3()
  sources.forEach(({ positions, matrix }, source) => {
    for (let i = 0; i + 8 < positions.length; i += 9) {
      const a = new Vector3(positions[i], positions[i + 1], positions[i + 2]).applyMatrix4(matrix)
      const b = new Vector3(positions[i + 3], positions[i + 4], positions[i + 5]).applyMatrix4(matrix)
      const c = new Vector3(positions[i + 6], positions[i + 7], positions[i + 8]).applyMatrix4(matrix)
      const normal = new Vector3().crossVectors(edge1.subVectors(b, a), edge2.subVectors(c, a)), doubled = normal.length()
      if (doubled > 0) faces.push({ a, b, c, normal: normal.divideScalar(doubled), area: doubled / 2, source })
    }
  })
  const out = new Vector3()
  for (const face of faces) if (face.normal.dot(toViewer) >= FACING) out.addScaledVector(face.normal, face.area)
  if (out.lengthSq() === 0) return null
  out.normalize()

  let low = Infinity, high = -Infinity
  for (const face of faces) for (const vertex of [face.a, face.b, face.c]) { const h = vertex.dot(out); low = Math.min(low, h); high = Math.max(high, h) }
  const height = (face: Face) => (face.a.dot(out) + face.b.dot(out) + face.c.dot(out)) / 3
  const shown = faces.filter(face => face.normal.dot(out) >= FACING).sort((one, other) => height(other) - height(one))
  let top = shown.length
  for (let i = 1; i < shown.length; i++) if (height(shown[i - 1]) - height(shown[i]) > LAYER_GAP * (high - low)) { top = i; break }
  const layer = shown.slice(0, top)

  // Two axes across the surface, to take the middle of its outline (not of its triangles: a cap is finely cut at its rim).
  const across = new Vector3().crossVectors(out, Math.abs(out.x) < 0.9 ? new Vector3(1, 0, 0) : new Vector3(0, 1, 0)).normalize()
  const along = new Vector3().crossVectors(out, across)
  let minU = Infinity, maxU = -Infinity, minV = Infinity, maxV = -Infinity, area = 0, lift = 0
  const share = new Map<number, number>()
  for (const face of layer) {
    for (const vertex of [face.a, face.b, face.c]) {
      const u = vertex.dot(across), v = vertex.dot(along)
      minU = Math.min(minU, u); maxU = Math.max(maxU, u); minV = Math.min(minV, v); maxV = Math.max(maxV, v)
    }
    area += face.area; lift += height(face) * face.area
    share.set(face.source, (share.get(face.source) ?? 0) + face.area)
  }
  const point = new Vector3().addScaledVector(across, (minU + maxU) / 2).addScaledVector(along, (minV + maxV) / 2).addScaledVector(out, lift / area)
  const source = [...share].sort((one, other) => other[1] - one[1])[0][0]
  return { point: point.applyMatrix4(new Matrix4().copy(sources[source].matrix).invert()), source }
}
