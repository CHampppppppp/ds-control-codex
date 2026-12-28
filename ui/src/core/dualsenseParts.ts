import {
  AdditiveBlending,
  BackSide,
  BufferAttribute,
  BufferGeometry,
  Box3,
  Color,
  Group,
  LineBasicMaterial,
  LineSegments,
  Material,
  Mesh,
  MeshBasicMaterial,
  MeshStandardMaterial,
  Object3D,
  Vector3
} from 'three'
import type { ControllerInputId } from '../contracts'

export interface ComponentDescriptor {
  center: Vector3
  size: Vector3
  triangleCount: number
}

export interface DualSensePartMesh {
  mesh: Mesh<BufferGeometry, Material>
  material: MeshStandardMaterial | null
  halo: Mesh<BufferGeometry, MeshBasicMaterial>
  restPosition: Vector3
  restRotation: Mesh['rotation']
  baseColor: Color
  baseEmissive: Color
  baseEmissiveIntensity: number
  baseRoughness: number
  highlight: number
  /** Animated halo opacity. Carries selection, hover, conflict, and mapped state. */
  emphasis: number
  /**
   * Last discrete state applied to this part's materials. The render loop
   * compares against these to tell "nothing changed" from "still animating",
   * so it can stop submitting frames once the scene is at rest.
   */
  pressed: boolean
  focused: boolean
  tone: string
  symbolMaterial?: LineBasicMaterial
}

export interface SplitDualSenseResult {
  raycastMeshes: Mesh[]
  parts: Map<ControllerInputId, DualSensePartMesh[]>
}

interface GeometryComponent extends ComponentDescriptor {
  sourceIndices: Uint32Array
  /** Its own geometry, around its centre. Made only for a part: the rest of the model stays in one piece. */
  build(): BufferGeometry
}

const FACE_BUTTONS: Array<[ControllerInputId, number, number]> = [
  ['buttonA', 0.6225, 0.129],
  ['buttonB', 0.7702, 0.2757],
  ['buttonX', 0.4764, 0.276],
  ['buttonY', 0.6225, 0.423]
]

const DPAD_BUTTONS: Array<[ControllerInputId, number, number]> = [
  ['dpadUp', -0.6202, 0.3726],
  ['dpadDown', -0.6262, 0.1801],
  ['dpadLeft', -0.7195, 0.2796],
  ['dpadRight', -0.5274, 0.2735]
]

const distance2d = (descriptor: ComponentDescriptor, x: number, y: number): number =>
  Math.hypot(descriptor.center.x - x, descriptor.center.y - y)

export const classifyDualSenseComponent = (
  descriptor: ComponentDescriptor,
  sourceMeshIndex: number
): ControllerInputId | null => {
  const { center, size, triangleCount } = descriptor

  if (sourceMeshIndex === 0) {
    if (
      Math.abs(center.x) < 0.04 &&
      center.y > 0.4 &&
      size.x > 0.72 &&
      size.y > 0.2
    ) {
      return 'touchpad'
    }
    if (
      Math.abs(Math.abs(center.x) - 0.3176) < 0.035 &&
      Math.abs(center.y) < 0.04 &&
      size.x > 0.22 &&
      size.x < 0.3
    ) {
      return center.x < 0 ? 'leftStickClick' : 'rightStickClick'
    }
    return null
  }

  if (sourceMeshIndex !== 1) return null

  if (triangleCount >= 700 && triangleCount <= 1_200 && size.x < 0.17 && size.y < 0.17) {
    const face = FACE_BUTTONS.find(([, x, y]) => distance2d(descriptor, x, y) < 0.035)
    if (face) return face[0]
  }

  if (
    triangleCount >= 1_500 &&
    triangleCount <= 3_100 &&
    size.x < 0.18 &&
    size.y < 0.18
  ) {
    const direction = DPAD_BUTTONS.find(([, x, y]) => distance2d(descriptor, x, y) < 0.04)
    if (direction) return direction[0]
  }

  if (
    Math.abs(Math.abs(center.x) - 0.3176) < 0.035 &&
    Math.abs(center.y) < 0.04 &&
    size.x > 0.22 &&
    size.x < 0.3
  ) {
    return center.x < 0 ? 'leftStickClick' : 'rightStickClick'
  }

  if (
    Math.abs(Math.abs(center.x) - 0.4672) < 0.04 &&
    Math.abs(center.y - 0.4965) < 0.05 &&
    size.x < 0.08 &&
    size.y < 0.12
  ) {
    return center.x < 0 ? 'view' : 'menu'
  }

  if (
    Math.abs(center.x) < 0.08 &&
    center.y > -0.05 &&
    center.y < 0.08 &&
    center.z > 0.22 &&
    size.x < 0.17 &&
    size.y < 0.13 &&
    triangleCount >= 1_100
  ) {
    return 'home'
  }

  if (
    Math.abs(Math.abs(center.x) - 0.6235) < 0.055 &&
    Math.abs(center.y - 0.595) < 0.055 &&
    center.z > 0
  ) {
    return center.x < 0 ? 'leftShoulder' : 'rightShoulder'
  }

  if (
    Math.abs(Math.abs(center.x) - 0.6052) < 0.055 &&
    Math.abs(center.y - 0.5742) < 0.055 &&
    center.z < 0
  ) {
    return center.x < 0 ? 'leftTrigger' : 'rightTrigger'
  }

  return null
}

/** The same number for vertices at the same place (to 0.00001). An open hash table over whole numbers: the model has over a
 *  hundred thousand corners, and text for each of them held the page still for half a second. */
const placesOf = (positions: BufferAttribute): { place: Uint32Array; count: number } => {
  const vertices = positions.count, place = new Uint32Array(vertices), at = new Int32Array(vertices * 3)
  let size = 16
  while (size < vertices * 2) size *= 2
  const table = new Int32Array(size).fill(-1)
  let count = 0
  for (let vertex = 0; vertex < vertices; vertex += 1) {
    const x = Math.round(positions.getX(vertex) * 100_000), y = Math.round(positions.getY(vertex) * 100_000), z = Math.round(positions.getZ(vertex) * 100_000)
    let slot = (Math.imul(x, 73_856_093) ^ Math.imul(y, 19_349_663) ^ Math.imul(z, 83_492_791)) & (size - 1)
    for (;;) {
      const known = table[slot]
      if (known < 0) {
        at[count * 3] = x; at[count * 3 + 1] = y; at[count * 3 + 2] = z
        table[slot] = count; place[vertex] = count; count += 1
        break
      }
      if (at[known * 3] === x && at[known * 3 + 1] === y && at[known * 3 + 2] === z) { place[vertex] = known; break }
      slot = (slot + 1) & (size - 1)
    }
  }
  return { place, count }
}

/** The corners `sourceIndices` of `geometry`, moved by `-center`. */
const cutOut = (geometry: BufferGeometry, sourceIndices: Uint32Array, center: Vector3): BufferGeometry => {
  const cut = new BufferGeometry()
  for (const [name, source] of Object.entries(geometry.attributes)) {
    const attribute = source as BufferAttribute, { itemSize } = attribute
    const ArrayType = attribute.array.constructor as new (length: number) => BufferAttribute['array']
    const values = new ArrayType(sourceIndices.length * itemSize)
    const shift = name === 'position' ? [center.x, center.y, center.z] : null
    for (let corner = 0; corner < sourceIndices.length; corner += 1) {
      for (let component = 0; component < itemSize; component += 1) {
        values[corner * itemSize + component] = attribute.getComponent(sourceIndices[corner], component) - (shift ? shift[component] : 0)
      }
    }
    cut.setAttribute(name, new BufferAttribute(values, itemSize, attribute.normalized))
  }
  cut.computeBoundingBox()
  cut.computeBoundingSphere()
  return cut
}

export const splitBufferGeometryIntoComponents = (
  geometry: BufferGeometry
): GeometryComponent[] => {
  const positions = geometry.getAttribute('position') as BufferAttribute | undefined
  if (!positions) return []
  const indices = geometry.getIndex()
  const corners = indices?.count ?? positions.count
  const triangleCount = corners / 3
  const { place, count: places } = placesOf(positions)
  const vertexOf = new Uint32Array(corners)
  for (let corner = 0; corner < corners; corner += 1) vertexOf[corner] = indices ? indices.getX(corner) : corner

  // The triangles at each place, one place after another: `around[from[p]]` up to `around[from[p + 1]]`.
  const from = new Uint32Array(places + 1)
  for (let corner = 0; corner < corners; corner += 1) from[place[vertexOf[corner]] + 1] += 1
  for (let at = 0; at < places; at += 1) from[at + 1] += from[at]
  const around = new Uint32Array(corners), filled = from.slice()
  for (let corner = 0; corner < corners; corner += 1) around[filled[place[vertexOf[corner]]]++] = Math.floor(corner / 3)

  const visited = new Uint8Array(triangleCount), walked = new Uint8Array(places)
  const pending = new Uint32Array(triangleCount), members = new Uint32Array(triangleCount)
  const components: GeometryComponent[] = []
  for (let start = 0; start < triangleCount; start += 1) {
    if (visited[start]) continue
    let waiting = 1, count = 0
    pending[0] = start
    visited[start] = 1
    const bounds = new Box3(), point = new Vector3()
    while (waiting > 0) {
      const triangle = pending[--waiting]
      members[count++] = triangle
      for (let corner = triangle * 3; corner < triangle * 3 + 3; corner += 1) {
        const vertex = vertexOf[corner], at = place[vertex]
        bounds.expandByPoint(point.fromBufferAttribute(positions, vertex))
        if (walked[at]) continue
        walked[at] = 1
        for (let next = from[at]; next < from[at + 1]; next += 1) {
          const neighbor = around[next]
          if (visited[neighbor]) continue
          visited[neighbor] = 1
          pending[waiting++] = neighbor
        }
      }
    }
    const sourceIndices = new Uint32Array(count * 3)
    for (let member = 0; member < count; member += 1) {
      for (let corner = 0; corner < 3; corner += 1) sourceIndices[member * 3 + corner] = vertexOf[members[member] * 3 + corner]
    }
    const center = bounds.getCenter(new Vector3())
    components.push({
      center,
      size: bounds.getSize(new Vector3()),
      triangleCount: count,
      sourceIndices,
      build: () => cutOut(geometry, sourceIndices, center)
    })
  }
  return components
}

/** One source mesh, cut: its parts, and what is left of it. */
interface CutMesh { parts: { input: ControllerInputId; geometry: BufferGeometry; center: Vector3 }[]; rest: BufferGeometry }
/** By the geometry it was cut from. Every scene of a window is made of the same parsed model (`loadDualSense`), and a page turn
 *  makes a new scene: the cutting is done once. Disposing a geometry frees its copy on the graphics card only. */
const cuts = new WeakMap<BufferGeometry, CutMesh>()
const cut = (geometry: BufferGeometry, sourceMeshIndex: number): CutMesh => {
  const known = cuts.get(geometry)
  if (known) return known
  const parts: CutMesh['parts'] = [], left: Uint32Array[] = []
  for (const component of splitBufferGeometryIntoComponents(geometry)) {
    const input = classifyDualSenseComponent(component, sourceMeshIndex)
    if (input) parts.push({ input, geometry: component.build(), center: component.center })
    else left.push(component.sourceIndices)
  }
  const indices = new Uint32Array(left.reduce((sum, each) => sum + each.length, 0))
  let at = 0
  for (const each of left) { indices.set(each, at); at += each.length }
  const rest = geometry.clone()
  rest.setIndex(new BufferAttribute(indices, 1))
  rest.computeBoundingBox()
  rest.computeBoundingSphere()
  const made = { parts, rest }
  cuts.set(geometry, made)
  return made
}

const cloneMaterial = (material: Material | Material[]): Material =>
  (Array.isArray(material) ? material[0] : material).clone()

export const styleDualSensePartMaterial = (
  input: ControllerInputId,
  material: MeshStandardMaterial | null
): void => {
  if (!material) return
  if (input === 'touchpad') {
    material.map = null
    material.color.set('#f4f3ef')
    material.roughness = 0.56
    material.metalness = 0.015
    return
  }
  if (input.startsWith('dpad')) {
    material.color.set('#b5b4b1')
    material.roughness = 0.42
    return
  }
  if (['buttonA', 'buttonB', 'buttonX', 'buttonY', 'view', 'menu'].includes(input)) {
    if (input.startsWith('button')) material.map = null
    material.color.set('#bbbcbf')
    material.roughness = 0.36
  }
}

const symbolGeometry = (input: ControllerInputId, z: number): BufferGeometry | null => {
  const size = 0.037
  const points: number[] = []
  const segment = (x1: number, y1: number, x2: number, y2: number): void => {
    points.push(x1, y1, z, x2, y2, z)
  }
  if (input === 'buttonA') {
    segment(-size, -size, size, size)
    segment(-size, size, size, -size)
  } else if (input === 'buttonX') {
    segment(-size, -size, size, -size)
    segment(size, -size, size, size)
    segment(size, size, -size, size)
    segment(-size, size, -size, -size)
  } else if (input === 'buttonY') {
    segment(0, size * 1.12, size, -size * 0.78)
    segment(size, -size * 0.78, -size, -size * 0.78)
    segment(-size, -size * 0.78, 0, size * 1.12)
  } else if (input === 'buttonB') {
    const steps = 28
    for (let index = 0; index < steps; index += 1) {
      const start = (index / steps) * Math.PI * 2
      const end = ((index + 1) / steps) * Math.PI * 2
      segment(Math.cos(start) * size, Math.sin(start) * size, Math.cos(end) * size, Math.sin(end) * size)
    }
  } else {
    return null
  }
  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new BufferAttribute(new Float32Array(points), 3))
  return geometry
}

const addFaceButtonSymbols = (parts: Map<ControllerInputId, DualSensePartMesh[]>): void => {
  for (const input of ['buttonA', 'buttonB', 'buttonX', 'buttonY'] as ControllerInputId[]) {
    const records = parts.get(input)
    if (!records?.length) continue
    const front = [...records].sort((left, right) => right.restPosition.z - left.restPosition.z)[0]
    front.mesh.geometry.computeBoundingBox()
    const z = (front.mesh.geometry.boundingBox?.max.z ?? 0.03) + 0.0016
    const geometry = symbolGeometry(input, z)
    if (!geometry) continue
    const material = new LineBasicMaterial({
      color: '#464b55',
      transparent: true,
      opacity: 0.96,
      toneMapped: false
    })
    const symbol = new LineSegments(geometry, material)
    symbol.name = `dualsense-symbol:${input}`
    symbol.renderOrder = 85
    front.mesh.add(symbol)
    front.symbolMaterial = material
  }
}

export const splitDualSenseIntoParts = (model: Object3D): SplitDualSenseResult => {
  const sourceMeshes: Mesh[] = []
  model.traverse((object) => {
    if (object instanceof Mesh && object.geometry instanceof BufferGeometry) {
      sourceMeshes.push(object)
    }
  })

  const raycastMeshes: Mesh[] = []
  const parts = new Map<ControllerInputId, DualSensePartMesh[]>()
  sourceMeshes.forEach((sourceMesh, sourceMeshIndex) => {
    const parent = sourceMesh.parent
    if (!parent) return
    const sourceGeometry = sourceMesh.geometry
    const { parts: found, rest } = cut(sourceGeometry, sourceMeshIndex)
    const componentGroup = new Group()
    componentGroup.name = `${sourceMesh.name || 'mesh'}:components`
    componentGroup.position.copy(sourceMesh.position)
    componentGroup.quaternion.copy(sourceMesh.quaternion)
    componentGroup.scale.copy(sourceMesh.scale)
    componentGroup.visible = sourceMesh.visible
    componentGroup.renderOrder = sourceMesh.renderOrder
    parent.add(componentGroup)

    for (const { input, geometry, center } of found) {
      const material = cloneMaterial(sourceMesh.material)
      const componentMesh = new Mesh(geometry, material)
      componentMesh.name = `dualsense-part:${input}`
      componentMesh.position.copy(center)
      componentMesh.castShadow = sourceMesh.castShadow
      componentMesh.receiveShadow = sourceMesh.receiveShadow
      componentMesh.userData.controllerInput = input
      componentGroup.add(componentMesh)
      raycastMeshes.push(componentMesh)

      const standardMaterial = material instanceof MeshStandardMaterial ? material : null
      styleDualSensePartMaterial(input, standardMaterial)
      const haloMaterial = new MeshBasicMaterial({
        // No colour of its own: DualSenseScene gives the halo its tone's colour before it is ever shown.
        transparent: true,
        opacity: 0,
        side: BackSide,
        depthWrite: false,
        blending: AdditiveBlending,
        toneMapped: false
      })
      const halo = new Mesh(geometry, haloMaterial)
      halo.name = `dualsense-glow:${input}`
      halo.scale.setScalar(1.09)
      halo.renderOrder = 70
      halo.visible = false
      componentMesh.add(halo)

      const record: DualSensePartMesh = {
        mesh: componentMesh as Mesh<BufferGeometry, Material>,
        material: standardMaterial,
        halo,
        restPosition: componentMesh.position.clone(),
        restRotation: componentMesh.rotation.clone(),
        baseColor: standardMaterial?.color.clone() ?? new Color(),
        baseEmissive: standardMaterial?.emissive.clone() ?? new Color(0, 0, 0),
        baseEmissiveIntensity: standardMaterial?.emissiveIntensity ?? 0,
        baseRoughness: standardMaterial?.roughness ?? 0.5,
        highlight: 0,
        emphasis: 0,
        pressed: false,
        focused: false,
        tone: 'none'
      }
      parts.set(input, [...(parts.get(input) ?? []), record])
    }

    sourceMesh.geometry = rest
    sourceGeometry.dispose()
  })

  addFaceButtonSymbols(parts)
  return { raycastMeshes, parts }
}
