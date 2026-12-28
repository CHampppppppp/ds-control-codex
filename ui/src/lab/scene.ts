// LAB-AIRDRAW: the 3D canvas. A stroke is three.js's TubeGeometry along a CatmullRom curve, its rings scaled to the R2
// depth recorded at each point; rebuilt at most once per frame while it grows. The pen drops a line to the floor so its
// depth reads at a glance. Camera: OrbitControls for the mouse; `steer` for the sticks.
//
// TASTE-305: it stands on the stage (draws only when something changed, stops while hidden, no background of its own)
// and wears the theme through the material factory: the grid in the line colour, the depth guide, the pen's ring and
// stem and the beam in 光. The strokes — and the pen tip, which shows the ink about to be laid — are own colours: the
// one colour in this file that comes from the content.
import {
  BufferAttribute, BufferGeometry, CatmullRomCurve3, CylinderGeometry, DoubleSide, GridHelper, Group,
  Line, LineBasicMaterial, Mesh, MeshBasicMaterial, PerspectiveCamera, Quaternion, RingGeometry, SphereGeometry, Spherical, TubeGeometry, Vector3,
  type Material,
} from 'three'
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js'
import { POINTER_REACH, type TrackingMode } from './tracker'
import { disposeSceneResources } from '../core/sceneTeardown'
import { createStage, type StageLook } from '../core/stage'
import { createStageMaterials, DEPTH_LAYER, type OwnLook } from '../core/stageMaterials'
import { nativeBridge } from '../bridge'
import { WHITE } from '../theme/color'

const SIDES = 8, FLOOR = -1.4
/** Sticks: full push turns this many rad/s, or moves this many camera-distances a second. */
const TURN = 2.2, TRAVEL = 0.9, DEAD = 0.12
const shaped = (v: number) => Math.sign(v) * Math.max(0, (Math.abs(v) - DEAD) / (1 - DEAD)) ** 2

export class Stroke {
  readonly mesh = new Mesh<BufferGeometry, Material>(new BufferGeometry())
  private points: Vector3[] = []
  private radii: number[] = []
  private dirty = false
  /** `look`: the stroke's own colour in the three textures (from the material factory). */
  constructor(readonly look: OwnLook) { this.mesh.frustumCulled = false; this.mesh.layers.enable(DEPTH_LAYER) }
  get last(): Vector3 | undefined { return this.points.at(-1) }
  add(point: Vector3, radius: number) { this.points.push(point.clone()); this.radii.push(radius); this.dirty = true }
  /** Rebuilds the tube if points arrived since the last frame. */
  update(): boolean {
    if (!this.dirty || this.points.length < 2) return false
    this.dirty = false
    const segments = this.points.length - 1
    const curve = new CatmullRomCurve3(this.points), tube = new TubeGeometry(curve, segments, 1, SIDES, false)
    // Ring i sits at radius 1 around the curve's point at i / segments (points arrive about evenly spaced, so it lines
    // up with point i): scale it to the radius recorded there.
    const position = tube.getAttribute('position'), v = new Vector3(), centre = new Vector3()
    for (let i = 0; i <= segments; i++) {
      curve.getPointAt(i / segments, centre); const r = this.radii[i]
      for (let k = 0; k <= SIDES; k++) {
        const at = i * (SIDES + 1) + k
        v.fromBufferAttribute(position, at).sub(centre).multiplyScalar(r).add(centre)
        position.setXYZ(at, v.x, v.y, v.z)
      }
    }
    this.mesh.geometry.dispose(); this.mesh.geometry = tube
    return true
  }
}

/** Input axes are screen right, screen up and toward the seated viewer. */
export function screenToWorld(point: Vector3, camera: PerspectiveCamera, origin: Vector3): Vector3 {
  return point.clone().applyQuaternion(camera.quaternion).add(origin)
}

export interface LabScene {
  viewRevision(): number
  project(position: Vector3, mode: TrackingMode): Vector3
  pen(position: Vector3, radius: number, color: string, drawing: boolean): void
  begin(color: string): Stroke
  undo(): boolean
  clear(): void
  /** How many strokes the drawing has. */
  count(): number
  resetView(): void
  /** The floor's grid ends at the slab's right edge (its x at the page's top and bottom, CSS px of the page); null: nowhere. */
  floorEdge(edge: { top: number; bottom: number } | null): void
  moveBrushDepth(input: number, dt: number): void
  /** Left stick looks around (orbits the target, game-style: right looks right, up looks up); right stick moves the
   *  view (up goes closer, sideways slides). Sticks −1…1, up +. Returns how far it went (radians, or camera-distances). */
  steer(lx: number, ly: number, rx: number, ry: number, dt: number): number
  dispose(): void
}

/** Further right than any window. */
const NO_EDGE = 1e6

export function createLabScene(host: HTMLElement): LabScene | null {
  const camera = new PerspectiveCamera(50, 1, 0.01, 100)
  const materials = createStageMaterials()
  const list: Stroke[] = []
  let controls: OrbitControls | null = null
  let penColor = ''
  // The pen tip shows the ink about to be laid; it takes the ink's colour with the first sample.
  const penLook = materials.own(WHITE)
  const grid = new GridHelper(8, 32)
  const depthGuide = new GridHelper(1, 12)
  const ring = new Mesh(new RingGeometry(0.06, 0.08, 32), new MeshBasicMaterial({ transparent: true, opacity: 0.6, side: DoubleSide }))
  const stem = new Mesh(new CylinderGeometry(0.004, 0.004, 1, 6), new MeshBasicMaterial({ transparent: true, opacity: 0.35 }))
  const beamPoints = new BufferAttribute(new Float32Array(6), 3)
  const beam = new Line(new BufferGeometry().setAttribute('position', beamPoints), new LineBasicMaterial({ transparent: true, opacity: 0.55 }))
  const pen = new Mesh<SphereGeometry, Material>(new SphereGeometry(1, 24, 16), penLook.flat)
  // One colour per helper, set from the theme (the grid's own two-tone vertex colours are not used).
  grid.material.vertexColors = false
  grid.material.transparent = true
  grid.material.opacity = 0.5
  depthGuide.material.vertexColors = false
  // Strokes may run past the slab (「不截断」); the floor is the slab's own ground and stops at its leaning edge. Drawing-buffer px.
  const floorEdge = { value: new Vector3(NO_EDGE, NO_EDGE, 1) }
  grid.material.onBeforeCompile = shader => {
    shader.uniforms.floorEdge = floorEdge
    shader.fragmentShader = `uniform vec3 floorEdge;\n${shader.fragmentShader}`.replace('void main() {',
      'void main() {\n  if (gl_FragCoord.x > mix(floorEdge.y, floorEdge.x, gl_FragCoord.y / floorEdge.z)) discard;')
  }
  depthGuide.material.transparent = true
  depthGuide.material.opacity = 0.23
  depthGuide.material.depthWrite = false

  /** The theme changed (or the texture drawn): parameters only, nothing rebuilt. */
  const restyle = (look: StageLook): void => {
    materials.restyle(look)
    const c = materials.colors
    grid.material.color.set(c.line)
    for (const helper of [depthGuide.material, ring.material, stem.material, beam.material]) helper.color.set(c.acid)
    pen.material = strokeMaterial(penLook)
    for (const stroke of list) stroke.mesh.material = strokeMaterial(stroke.look)
  }
  /** A stroke is light laid in the air: in 辉光 it is drawn solid in its own colour, not as a dark body. */
  const strokeMaterial = (look: OwnLook): Material => materials.texture === 'holo' ? look.holo : look.flat

  const stage = createStage({
    kind: 'drawing',
    host, camera,
    activity: { isActive: () => nativeBridge.isActive, subscribe: listener => nativeBridge.subscribeActivity(listener) },
    frame: () => {
      list.at(-1)?.update()
      // Damping keeps the view gliding a little after the mouse lets go: keep drawing while it does.
      return controls?.update() ?? false
    },
    // REFIT (design.md §3.10 「不截断」): the canvas runs to the edges of the page (or of the full screen); a stroke drawn
    // past the frame is not cut. The camera fits the frame; the passes are as large as the canvas.
    bleedTo: element => element.closest<HTMLElement>('.b-full, .ds-stage'),
    resize: (width, height, canvas) => {
      camera.aspect = width / height; camera.updateProjectionMatrix()
      const ratio = Math.min(window.devicePixelRatio || 1, 2)
      materials.setResolution(canvas.width * ratio, canvas.height * ratio)
    },
    restyle,
    draw: materials.draw,
    materials: materials.all,
  })
  if (!stage) { materials.dispose(); return null }
  const { renderer, scene } = stage
  const requestRender = stage.requestRender

  // On the frame, not the canvas: the canvas lies over the whole page and takes no pointer (lab.css).
  controls = new OrbitControls(camera, host); controls.enableDamping = true; controls.maxDistance = 20
  controls.addEventListener('change', requestRender)
  const orbit = controls
  let brushDepth = 1
  const home = () => { brushDepth = 1; camera.position.set(2.2, 1.6, 4.2); orbit.target.set(0, 0, 0); orbit.update(); requestRender() }
  home()
  grid.position.y = FLOOR
  depthGuide.visible = false
  const guideRotation = new Quaternion().setFromAxisAngle(new Vector3(1, 0, 0), Math.PI / 2)
  scene.add(depthGuide)
  const strokes = new Group()
  pen.layers.enable(DEPTH_LAYER)
  beam.frustumCulled = false
  beam.visible = false
  scene.add(beam)
  const beamStart = new Vector3()
  let laser = false
  ring.rotation.x = -Math.PI / 2
  pen.visible = ring.visible = stem.visible = false   // until the first sample
  scene.add(grid, strokes, pen, ring, stem)

  const lastPosition = new Vector3()
  const lastOrientation = new Quaternion()
  let revision = 0

  return {
    floorEdge(edge) {
      const ratio = Math.min(window.devicePixelRatio || 1, 2)   // as the size above
      floorEdge.value.set(edge ? edge.top * ratio : NO_EDGE, edge ? edge.bottom * ratio : NO_EDGE, Math.max(1, stage.view.height * ratio))
      requestRender()
    },
    viewRevision() {
      if (lastPosition.distanceToSquared(camera.position) > 1e-10 ||
          lastOrientation.angleTo(camera.quaternion) > 1e-5) {
        lastPosition.copy(camera.position)
        lastOrientation.copy(camera.quaternion)
        revision++
      }
      return revision
    },
    project(position, mode) {
      const point = position.clone()
      laser = mode === 'pointer'
      depthGuide.visible = laser
      if (!laser) return screenToWorld(point, camera, orbit.target)

      // Depth is adjustable along the ray so one stroke can span several distances.
      const distance = camera.position.distanceTo(orbit.target)
      const depth = distance * brushDepth
      depthGuide.position.copy(screenToWorld(new Vector3(0, 0, -depth), camera, camera.position))
      depthGuide.quaternion.copy(camera.quaternion).multiply(guideRotation)
      depthGuide.scale.setScalar(depth * 0.75)
      const forward = Math.max(0.35, 1 - point.z / POINTER_REACH)
      point.set(point.x / POINTER_REACH * depth / forward, point.y / POINTER_REACH * depth / forward, -depth)
      // The visible beam originates just below the view, representing the physical controller.
      beamStart.set(0, -distance * 0.55, -distance * 0.1).applyQuaternion(camera.quaternion).add(camera.position)
      return screenToWorld(point, camera, camera.position)
    },
    pen(position, radius, color, drawing) {
      beam.visible = laser
      if (laser) {
        beamPoints.setXYZ(0, beamStart.x, beamStart.y, beamStart.z)
        beamPoints.setXYZ(1, position.x, position.y, position.z)
        beamPoints.needsUpdate = true
      }
      pen.visible = ring.visible = stem.visible = true
      pen.position.copy(position); pen.scale.setScalar(Math.max(0.012, radius) * (drawing ? 1 : 1.4))
      if (color !== penColor) { penColor = color; penLook.set(color) }
      ring.position.set(position.x, FLOOR + 0.002, position.z)
      const height = Math.max(0.001, position.y - FLOOR); stem.position.set(position.x, FLOOR + height / 2, position.z); stem.scale.y = height
      requestRender()
    },
    begin(color) {
      list.at(-1)?.update()
      const stroke = new Stroke(materials.own(color))
      stroke.mesh.material = strokeMaterial(stroke.look)
      list.push(stroke); strokes.add(stroke.mesh); requestRender()
      return stroke
    },
    undo() {
      const stroke = list.pop(); if (!stroke) return false
      strokes.remove(stroke.mesh); disposeSceneResources(stroke.mesh); materials.release(stroke.look); requestRender(); return true
    },
    clear() { while (list.length) this.undo() },
    count: () => list.length,
    resetView: home,
    moveBrushDepth(input, dt) {
      brushDepth = Math.min(2.5, Math.max(0.25, brushDepth * Math.exp(shaped(input) * dt)))
      if (laser && shaped(input) !== 0) requestRender()
    },
    steer(lx, ly, rx, ry, dt) {
      const turn = { x: shaped(lx) * TURN * dt, y: shaped(ly) * TURN * dt }, move = { x: shaped(rx) * TRAVEL * dt, y: shaped(ry) * TRAVEL * dt }
      if (!turn.x && !turn.y && !move.x && !move.y) return 0
      const around = new Spherical().setFromVector3(camera.position.clone().sub(orbit.target))
      around.theta -= turn.x
      around.phi = Math.min(Math.PI - 0.05, Math.max(0.05, around.phi + turn.y))
      around.radius = Math.min(orbit.maxDistance, Math.max(0.3, around.radius * (1 - move.y)))
      const side = new Vector3().setFromMatrixColumn(camera.matrix, 0).multiplyScalar(move.x * around.radius)
      orbit.target.add(side)
      camera.position.setFromSpherical(around).add(orbit.target)
      camera.lookAt(orbit.target)
      requestRender()
      return Math.abs(turn.x) + Math.abs(turn.y) + Math.abs(move.x) + Math.abs(move.y)
    },
    dispose() { orbit.removeEventListener('change', requestRender); orbit.dispose(); stage.dispose(); materials.dispose() },
  }
}
