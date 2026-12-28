// LAB-DICE: the solids that can be thrown. Each is a convex polyhedron in metres, centred on its centre of mass:
// five dice are Platonic solids, the ten-sided one a pentagonal trapezohedron; the coin is a 20-sided prism. Faces,
// edges, the separating-axis sets and the
// moments of inertia are all derived from the vertices, so a new solid is only a vertex list and its numbering.
import { Vector3 } from 'three'

/** What can be thrown. `d100` is a pair of ten-sided dice, one for the tens and one for the units. */
export const kinds = ['d4', 'd6', 'd8', 'd10', 'd12', 'd20', 'd100', 'coin'] as const
export type Kind = typeof kinds[number]
/** The solids themselves: `d10t` is the ten-sided die marked 00–90. */
export type Solid = Exclude<Kind, 'd100'> | 'd10t'
/** A finger in the box: an upright post, moved by the touchpad, that nothing can move (`DiceWorld.touch`). */
export const FINGER = { radius: 0.006, height: 0.03 }
/** How many values a throw of this kind can show. */
export const sides: Record<Kind, number> = { d4: 4, d6: 6, d8: 8, d10: 10, d12: 12, d20: 20, d100: 100, coin: 2 }

export interface Shape {
  kind: Solid | 'finger'
  vertices: Vector3[]
  /** Vertex indices, counter-clockwise seen from outside. */
  faces: number[][]
  normals: Vector3[]
  /** Face normals, one per parallel pair (separating-axis candidates). */
  axes: Vector3[]
  edges: [number, number][]
  /** Edge directions, one per parallel set. */
  edgeDirs: Vector3[]
  /** Of the bounding sphere. */
  radius: number
  /** Principal moments of inertia per unit mass, about the body's x, y, z. */
  inertia: Vector3
  /** What is read at rest: the value whose direction points most nearly up. */
  reads: { dir: Vector3; value: number }[]
  /** The value printed on each face (0: nothing). The d4 prints its corners' values instead (`vertexValues`). */
  faceValues: number[]
  vertexValues?: number[]
  /** What is printed for a face when it is not its value: the ten-sided dice show 0–9 and 00–90 for 1–10. */
  faceText?: string[]
}

const PHI = (1 + Math.sqrt(5)) / 2
const EPS = 1e-6

function signs(points: [number, number, number][]): Vector3[] {
  const out = new Map<string, Vector3>()
  for (const [x, y, z] of points) for (const sx of [1, -1]) for (const sy of [1, -1]) for (const sz of [1, -1]) {
    const v = new Vector3(x * sx, y * sy, z * sz)
    out.set(`${v.x.toFixed(6)},${v.y.toFixed(6)},${v.z.toFixed(6)}`, v)
  }
  return [...out.values()]
}

function vertexList(kind: Solid | 'finger'): Vector3[] {
  const scaled = (points: Vector3[], radius: number) => { const by = radius / points[0].length(); return points.map(p => p.multiplyScalar(by)) }
  switch (kind) {
    case 'd4': return scaled([[1, 1, 1], [1, -1, -1], [-1, 1, -1], [-1, -1, 1]].map(([x, y, z]) => new Vector3(x, y, z)), 0.0125)   // edge 20 mm
    case 'd6': return signs([[0.008, 0.008, 0.008]])                                                                                   // 16 mm
    case 'd8': return scaled(signs([[1, 0, 0], [0, 1, 0], [0, 0, 1]]), 0.0115)                                                          // edge 16 mm
    case 'd10': case 'd10t': {
      // A pentagonal trapezohedron: ten kites. Two apexes on the axis, and a ring of ten corners that zigzag just
      // enough above and below the middle for each kite to be flat.
      const ring = 0.0105, apex = ring * 1.05, cos = Math.cos(Math.PI / 5), zig = apex * (1 / cos - 1) / (1 / cos + 1)
      return [new Vector3(0, 0, apex), new Vector3(0, 0, -apex),
        ...Array.from({ length: 10 }, (_, i) => new Vector3(ring * Math.cos(i * Math.PI / 5), ring * Math.sin(i * Math.PI / 5), i % 2 ? -zig : zig))]
    }
    case 'd12': return scaled(signs([[1, 1, 1], [0, 1 / PHI, PHI], [1 / PHI, PHI, 0], [PHI, 0, 1 / PHI]]), 0.0125)
    case 'd20': return scaled(signs([[0, 1, PHI], [1, PHI, 0], [PHI, 0, 1]]), 0.0125)
    case 'finger': {
      const sides = 12, { radius, height } = FINGER
      return [height / 2, -height / 2].flatMap(z => Array.from({ length: sides }, (_, i) => new Vector3(radius * Math.cos(2 * Math.PI * i / sides), radius * Math.sin(2 * Math.PI * i / sides), z)))
    }
    case 'coin': {
      const sides = 20, radius = 0.0125, half = 0.0012
      return [half, -half].flatMap(z => Array.from({ length: sides }, (_, i) => new Vector3(radius * Math.cos(2 * Math.PI * i / sides), radius * Math.sin(2 * Math.PI * i / sides), z)))
    }
  }
}

/** The faces of a convex solid: every plane through three vertices that has all the others on one side. */
function hullFaces(vertices: Vector3[], scale: number): { faces: number[][]; normals: Vector3[] } {
  const faces: number[][] = [], normals: Vector3[] = [], tol = scale * 1e-5
  const n = new Vector3(), a = new Vector3(), b = new Vector3()
  for (let i = 0; i < vertices.length; i++) for (let j = i + 1; j < vertices.length; j++) for (let k = j + 1; k < vertices.length; k++) {
    n.crossVectors(a.subVectors(vertices[j], vertices[i]), b.subVectors(vertices[k], vertices[i]))
    if (n.length() < scale * scale * 1e-6) continue
    n.normalize()
    const d = n.dot(vertices[i])
    let above = false, below = false
    for (const v of vertices) { const s = n.dot(v) - d; if (s > tol) above = true; else if (s < -tol) below = true }
    if (above && below) continue
    if (above) n.negate()
    if (normals.some(known => known.dot(n) > 1 - EPS)) continue
    const normal = n.clone(), offset = normal.dot(vertices[i])
    const on = vertices.flatMap((v, index) => Math.abs(normal.dot(v) - offset) <= tol ? [index] : [])
    const centre = on.reduce((sum, index) => sum.add(vertices[index]), new Vector3()).divideScalar(on.length)
    const u = vertices[on[0]].clone().sub(centre).normalize(), w = normal.clone().cross(u)
    const angle = (index: number) => { const p = vertices[index].clone().sub(centre); return Math.atan2(p.dot(w), p.dot(u)) }
    faces.push(on.sort((p, q) => angle(p) - angle(q))); normals.push(normal)
  }
  return { faces, normals }
}

const unique = (dirs: Vector3[]) => dirs.reduce<Vector3[]>((kept, dir) => kept.some(k => Math.abs(k.dot(dir)) > 1 - EPS) ? kept : [...kept, dir], [])

/** Moments about x, y, z per unit mass, for uniform density: the solid cut into tetrahedra from the origin. */
function inertiaOf(vertices: Vector3[], faces: number[][]): Vector3 {
  let volume = 0
  const second = new Vector3()
  for (const face of faces) for (let i = 1; i + 1 < face.length; i++) {
    const a = vertices[face[0]], b = vertices[face[i]], c = vertices[face[i + 1]]
    const v = a.dot(b.clone().cross(c)) / 6
    volume += v
    for (const axis of ['x', 'y', 'z'] as const) second[axis] += v / 10 * (a[axis] ** 2 + b[axis] ** 2 + c[axis] ** 2 + a[axis] * b[axis] + a[axis] * c[axis] + b[axis] * c[axis])
  }
  second.divideScalar(volume)
  return new Vector3(second.y + second.z, second.x + second.z, second.x + second.y)
}

function build(kind: Solid | 'finger'): Shape {
  const vertices = vertexList(kind)
  const radius = Math.max(...vertices.map(v => v.length()))
  const { faces, normals } = hullFaces(vertices, radius)
  const edges: [number, number][] = []
  for (const face of faces) face.forEach((from, i) => { const to = face[(i + 1) % face.length]; if (from < to) edges.push([from, to]) })
  const faceValues = faces.map(() => 0)
  let reads: Shape['reads'], vertexValues: number[] | undefined, faceText: string[] | undefined
  if (kind === 'd4') {
    // A d4 has no top face: the value is the top corner's, printed upright beside that corner on the three faces around it.
    vertexValues = vertices.map((_, i) => i + 1)
    reads = vertices.map((v, i) => ({ dir: v.clone().normalize(), value: i + 1 }))
  } else if (kind === 'finger') {
    reads = []
  } else if (kind === 'coin') {
    normals.forEach((normal, i) => { if (Math.abs(normal.z) > 0.5) faceValues[i] = normal.z > 0 ? 1 : 2 })
    reads = [{ dir: new Vector3(0, 0, 1), value: 1 }, { dir: new Vector3(0, 0, -1), value: 2 }]
  } else if (kind === 'd10' || kind === 'd10t') {
    // Printed 0–9 (or 00–90), opposite faces adding up to 9; the face marked 0 counts ten.
    let digit = 0
    const text = (d: number) => kind === 'd10t' ? `${d}0` : String(d)
    faceText = faces.map(() => '')
    faces.forEach((_, i) => {
      if (faceValues[i]) return
      const opposite = normals.findIndex(normal => normal.dot(normals[i]) < -1 + EPS)
      faceValues[i] = digit || 10; faceText![i] = text(digit)
      faceValues[opposite] = 9 - digit; faceText![opposite] = text(9 - digit)
      digit += 1
    })
    reads = normals.map((dir, i) => ({ dir, value: faceValues[i] }))
  } else {
    // Opposite faces add up to one more than the number of faces, as on real dice.
    let next = 1
    faces.forEach((_, i) => {
      if (faceValues[i]) return
      const opposite = normals.findIndex(normal => normal.dot(normals[i]) < -1 + EPS)
      faceValues[i] = next; faceValues[opposite] = faces.length + 1 - next; next += 1
    })
    reads = normals.map((dir, i) => ({ dir, value: faceValues[i] }))
  }
  return {
    kind, vertices, faces, normals, edges, radius, faceValues, vertexValues, faceText, reads,
    axes: unique(normals),
    edgeDirs: unique(edges.map(([a, b]) => vertices[b].clone().sub(vertices[a]).normalize())),
    inertia: inertiaOf(vertices, faces),
  }
}

const built = new Map<Solid | 'finger', Shape>()
export function shapeOf(kind: Solid | 'finger'): Shape {
  let shape = built.get(kind)
  if (!shape) { shape = build(kind); built.set(kind, shape) }
  return shape
}

/** The solids of one throw: `count` of the kind, or for `d100` the tens die and the units die. */
export function solidsOf(kind: Kind, count: number): Shape[] {
  if (kind === 'd100') return [shapeOf('d10t'), shapeOf('d10')]
  return Array.from({ length: count }, () => shapeOf(kind))
}
