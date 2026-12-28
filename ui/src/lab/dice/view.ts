// LAB-DICE: the box seen from straight above (three.js). Scene axes are the box's: x right, y away from the player,
// z up at the viewer, so a throw comes up towards the camera and grows. The camera does not ride on the box: the box
// is carried about over a ground that stays put (`DiceWorld.box`), and what is inside keeps still until a wall reaches it.
//
// The look: a console's idea of a gaming table. The floor carries a wheel in light at its centre and a ruler round its
// edge; the box is rounded like the dice, its sides rising to a frame with a line of light around it, amber where it
// turns. What the dice and the box are made of is chosen (`materials.ts`): cut stones lit from within that colour
// the floor under them, diamonds, obsidian, steel; a box of glass, metal, wood or rubber. The coin is dark
// metal, 1 and 0. A bloom pass makes the light bleed.
// Every face of a solid has its own cell in one canvas texture (the emissive map): numbers upright towards a corner,
// pips on the cube, and on the d4 its corners' values the way a real one carries them.
//
// TASTE-306, REFIT: the theme sets colours and nothing else. The table stands on the stage (no background of its own: the
// slab shows through; frames only while something moves; none while hidden; the canvas runs to the page's edges, so a
// die thrown out of the box is not cut). Its lines of light are the theme's line colour, its accents and the finger 光;
// the lights are touched by the same. The light textures are drawn as white masks and tinted, so a theme change only
// sets colours. How it is rendered is the same in every theme and every texture: the film curve, the reflections, the
// bloom (left out only while the stage is degraded). The gems and the boxes keep their own colours and materials (a
// ruby is red and a wooden box brown in every theme); the coin, not a gem, is the theme's. The bars of the split-depth
// picture are black: they stand for the gaps of a screen, whatever the theme.
import {
  ACESFilmicToneMapping, AdditiveBlending, AmbientLight, BoxGeometry, BufferGeometry, CanvasTexture, CircleGeometry, Color, DirectionalLight, DoubleSide, Float32BufferAttribute, Group, LineBasicMaterial,
  LineSegments, Material, Mesh, MeshBasicMaterial, MeshPhysicalMaterial, MeshStandardMaterial, PMREMGenerator, PerspectiveCamera, PlaneGeometry, RingGeometry, SRGBColorSpace, ShaderMaterial, Shape as Outline, ShapeGeometry,
  Vector2, Vector3, type Camera, type Scene, type Texture, type WebGLRenderer, type WebGLRenderTarget,
} from 'three'
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js'
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js'
import type { Pass } from 'three/examples/jsm/postprocessing/Pass.js'
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js'
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js'
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js'
import { disposeSceneResources } from '../../core/sceneTeardown'
import { compileBeside } from '../../core/compileBeside'
import { createStage, type StageLook } from '../../core/stage'
import { deriveSolid } from '../../core/stageMaterials'
import { alpha as withAlpha, BLACK, mix, WHITE } from '../../theme/color'
import { nativeBridge } from '../../bridge'
import { boxLooks, gemLooks, type Box, type BoxLook, type Gem, type GemLook } from './materials'
import { BOX, type Body, type DiceWorld } from './physics'
import { FINGER, type Shape } from './shapes'

/** Room around the box for it to be carried about in. */
const FOV = 14, FIT = 1.4
const CELL = 256
/** An occlusion plane between the rim and the apex of a typical throw. */
const BAR_HEIGHT = 0.08, BAR_WIDTH = 4
const WALL_PULSES = 6
/** Line colours above 1 so the bloom picks them up. */
const glow = (hex: string, gain: number) => new Color(hex).multiplyScalar(gain)
/** Where nothing is drawn on a light texture: no light, no cover. Drawing is in white of this strength (a mask). */
const mask = (alpha: number) => withAlpha(WHITE, alpha)

/** The table's colours, from the theme (`deriveSolid`), and how the texture drawn wants them. */
interface Field {
  /** Lines of light, accents (the compass, the corners, a wall hit, a crit), and a muted one (a fumble). */
  line: string
  accent: string
  dim: string
  /** What is under the canvas (the ambient light leans to it), the coin's dark metal. */
  under: string
  coin: string
  /** Bloom is drawn (always, but while the stage is degraded). */
  bloom: boolean
}
/** Sets one material's colours from the field. */
type Paint = (field: Field) => void
/** A line colour at `gain`: above 1 where bloom is drawn, so the bloom picks it up; without bloom it would just clip. */
const lit = (field: Field, hex: string, gain: number) => new Color(hex).multiplyScalar(field.bloom ? gain : Math.min(1, gain))

/** How the box came to rest: on every highest face (or every coin alike), on all ones, or neither. */
export type Outcome = 'crit' | 'fumble' | null

export interface DiceView {
  /** The solids of a throw, in the simulation's order, and what the dice are made of (a coin is always its own metal). */
  show(shapes: Shape[], gem: Gem): void
  /** What the box is made of. */
  box(material: Box): void
  /** The solids where the simulation has them, the box where the player's hands have carried it, how much is going
   *  on inside (0 at rest … 1: the wheel turns with it), and where the finger is, if one is in the box. */
  sync(bodies: Body[], box: DiceWorld['box'], stir: number, finger: Vector3 | null): void
  splitDepth(enabled: boolean): void
  /** Light the nearest part of the rim using the existing wall hit's impulse. */
  flashWall(point: Vector3, gain: number): void
  /** The point of the box's floor under a point of the window (the mouse as a finger), in the box's axes. */
  locate(clientX: number, clientY: number): { x: number; y: number } | null
  /** The moment the result can be read: a ring of light spreads from each solid, the wheel and the edges flare. */
  reveal(bodies: Body[], outcome: Outcome): void
  dispose(): void
}

interface Label { text: string; x: number; y: number; up: [number, number]; size: number; underline?: boolean }

/** Where the pips of a die's face sit, in units of the face's inradius. */
const PIPS: Record<number, [number, number][]> = {
  1: [[0, 0]], 2: [[-1, 1], [1, -1]], 3: [[-1, 1], [0, 0], [1, -1]], 4: [[-1, 1], [1, 1], [-1, -1], [1, -1]],
  5: [[-1, 1], [1, 1], [0, 0], [-1, -1], [1, -1]], 6: [[-1, 1], [1, 1], [-1, 0], [1, 0], [-1, -1], [1, -1]],
}

/** Face `index` laid flat: its own right / up axes, its corners in them, and what is printed on it. */
function layout(shape: Shape, index: number) {
  const face = shape.faces[index], normal = shape.normals[index]
  const centre = face.reduce((sum, v) => sum.add(shape.vertices[v]), new Vector3()).divideScalar(face.length)
  const first = shape.vertices[face[0]].clone().sub(centre)
  // Upright towards a corner; on a square, towards the middle of an edge; on a ten-sided die's kite, towards its apex.
  const kite = shape.kind === 'd10' || shape.kind === 'd10t'
  const apex = kite ? shape.vertices[face.reduce((best, v) => Math.abs(shape.vertices[v].z) > Math.abs(shape.vertices[best].z) ? v : best)].clone().sub(centre) : null
  const up = (apex ?? (face.length === 4 ? first.add(shape.vertices[face[1]]).sub(centre) : first)).normalize()
  const right = up.clone().cross(normal)
  const corners = face.map(v => { const p = shape.vertices[v].clone().sub(centre); return [p.dot(right), p.dot(up)] as [number, number] })
  const reach = Math.max(...corners.map(([x, y]) => Math.hypot(x, y)))
  // The nearest edge: how big a thing fits round the middle.
  const inradius = Math.min(...corners.map(([x0, y0], i) => { const [x1, y1] = corners[(i + 1) % corners.length]; return Math.abs(x0 * (y1 - y0) - y0 * (x1 - x0)) / Math.hypot(x1 - x0, y1 - y0) }))
  const labels: Label[] = []
  const value = shape.faceValues[index]
  if (shape.vertexValues) {
    face.forEach((v, i) => { const [x, y] = corners[i], d = Math.hypot(x, y); labels.push({ text: String(shape.vertexValues![v]), x: x * 0.46, y: y * 0.46, up: [x / d, y / d], size: inradius * 0.8 }) })
  } else if (shape.kind === 'coin') {
    if (value) labels.push({ text: value === 1 ? '1' : '0', x: 0, y: 0, up: [0, 1], size: reach * 0.95 })
  } else if (value && shape.kind !== 'd6') {
    const text = shape.faceText?.[index] ?? String(value)
    labels.push({ text, x: 0, y: 0, up: [0, 1], size: inradius * (text.length > 1 ? 0.9 : 1.1) * (face.length === 3 ? 0.85 : 1), underline: shape.faces.length > 6 && (text === '6' || text === '9') })
  }
  // A six-sided die carries pips, not numerals.
  const pips = shape.kind === 'd6' ? PIPS[value].map(([x, y]) => [x * inradius * 0.5, y * inradius * 0.5] as [number, number]) : []
  return { centre, right, up, reach, inradius, labels, pips, coin: shape.kind === 'coin' ? value : 0 }
}

/** How far the edges are rounded, as a share of the distance from the centre to a face (the coin: of its half thickness). */
const ROUND = { die: 0.13, coin: 0.4 }

/** Unit vectors from `a` to `b` along the great circle, `steps` apart (ends included). */
function arc(a: Vector3, b: Vector3, steps: number): Vector3[] {
  const angle = a.angleTo(b)
  return Array.from({ length: steps + 1 }, (_, i) => {
    const t = i / steps
    return a.clone().multiplyScalar(Math.sin((1 - t) * angle)).addScaledVector(b, Math.sin(t * angle)).normalize()
  })
}
const stepsFor = (a: Vector3, b: Vector3) => Math.max(1, Math.ceil(a.angleTo(b) / (Math.PI / 9)))

/**
 * The solid with its edges and corners rounded (what is drawn; the simulation keeps the sharp solid around it): the
 * solid shrunk by the rounding radius, then every point within that radius of it. Faces stay flat and carry the
 * printing; an edge becomes a strip of a cylinder, a corner a patch of a sphere. Also the texture of what glows
 * (black elsewhere), and a line along the crest of each real edge.
 */
function build(shape: Shape, look: GemLook | null): { geometry: BufferGeometry; texture: CanvasTexture; crests: BufferGeometry } {
  const columns = Math.ceil(Math.sqrt(shape.faces.length)), size = columns * CELL
  const canvas = document.createElement('canvas'); canvas.width = canvas.height = size
  const context = canvas.getContext('2d')
  const coin = shape.kind === 'coin'
  // A die is lit from within: a little red everywhere, and its printing bright.
  if (context) {
    // A die is lit from within in its own colour; the coin's printing is a white mask the theme tints.
    if (look) { context.fillStyle = look.inner; context.fillRect(0, 0, size, size) } else context.clearRect(0, 0, size, size)
    context.textAlign = 'center'; context.textBaseline = 'middle'
  }

  const depth = shape.normals.map((normal, i) => normal.dot(shape.vertices[shape.faces[i][0]]))
  const cap = shape.normals.findIndex(normal => Math.abs(normal.z) > 0.5), wall = shape.normals.findIndex(normal => Math.abs(normal.z) < 0.5)
  const radius = coin ? depth[cap] * ROUND.coin : depth[0] * ROUND.die
  // The shrunk solid: every face moved in by the radius. A regular solid just scales; the coin scales across and along.
  const across = coin ? (depth[wall] - radius) / depth[wall] : (depth[0] - radius) / depth[0], along = coin ? (depth[cap] - radius) / depth[cap] : across
  const inner = shape.vertices.map(v => new Vector3(v.x * across, v.y * across, v.z * along))

  const positions: number[] = [], normals: number[] = [], uvs: number[] = []
  const blank: [number, number] = [1 / size, 1 - 1 / size]
  const outward = new Vector3(), ab = new Vector3(), ac = new Vector3()
  /** A triangle of the rounded surface: points are `inner[v] + radius · direction`, wound to face outwards. */
  const triangle = (corners: { at: Vector3; dir: Vector3; uv?: [number, number] }[]) => {
    const [a, b, c] = corners.map(corner => corner.at.clone().addScaledVector(corner.dir, radius))
    outward.copy(corners[0].dir).add(corners[1].dir).add(corners[2].dir)
    const order = ab.subVectors(b, a).cross(ac.subVectors(c, a)).dot(outward) >= 0 ? [0, 1, 2] : [0, 2, 1]
    for (const k of order) {
      const p = [a, b, c][k], { dir, uv = blank } = corners[k]
      positions.push(p.x, p.y, p.z); normals.push(dir.x, dir.y, dir.z); uvs.push(uv[0], uv[1])
    }
  }

  const between = new Map<string, number[]>()        // edge → the two faces it joins
  const around: number[][] = shape.vertices.map(() => [])
  shape.faces.forEach((face, index) => {
    const { centre, right, up, reach, labels, pips, inradius, coin: side } = layout(shape, index)
    const cx = (index % columns + 0.5) * CELL, cy = (Math.floor(index / columns) + 0.5) * CELL, scale = CELL * 0.47 / reach
    if (context) {
      context.fillStyle = context.strokeStyle = look ? look.ink : mask(1)
      if (side) {
        // A ring, and a dial of ticks inside it.
        const r = reach * scale
        context.lineWidth = CELL * 0.022
        context.beginPath(); context.arc(cx, cy, r * 0.78, 0, 2 * Math.PI); context.stroke()
        context.lineWidth = CELL * 0.012
        for (let i = 0; i < 40; i++) {
          const a = 2 * Math.PI * i / 40, long = i % 5 === 0 ? 0.6 : 0.66
          context.beginPath(); context.moveTo(cx + Math.cos(a) * r * long, cy + Math.sin(a) * r * long); context.lineTo(cx + Math.cos(a) * r * 0.71, cy + Math.sin(a) * r * 0.71); context.stroke()
        }
      }
      for (const [x, y] of pips) {
        context.beginPath(); context.arc(cx + x * scale, cy - y * scale, inradius * scale * (pips.length === 1 ? 0.26 : 0.17), 0, 2 * Math.PI); context.fill()
      }
      for (const label of labels) {
        const px = label.size * scale
        context.save()
        context.translate(cx + label.x * scale, cy - label.y * scale); context.rotate(Math.atan2(label.up[0], label.up[1]))
        context.font = `600 ${px}px "SF Mono", ui-monospace, Menlo, monospace`
        context.fillText(label.text, 0, px * 0.04)
        if (label.underline) context.fillRect(-px * 0.26, px * 0.5, px * 0.52, px * 0.08)
        context.restore()
      }
    }
    const normal = shape.normals[index]
    // The flat of the face keeps its place in the texture: a point of the drawn face is over the same point of the sharp one.
    const at = (v: number) => {
      const p = inner[v].clone().addScaledVector(normal, radius).sub(centre)
      return { at: inner[v], dir: normal, uv: [(cx + p.dot(right) * scale) / size, 1 - (cy - p.dot(up) * scale) / size] as [number, number] }
    }
    for (let i = 1; i + 1 < face.length; i++) triangle([at(face[0]), at(face[i]), at(face[i + 1])])
    face.forEach((v, i) => {
      around[v].push(index)
      const w = face[(i + 1) % face.length], key = v < w ? `${v}-${w}` : `${w}-${v}`
      between.set(key, [...(between.get(key) ?? []), index])
    })
  })

  const crest: number[] = []
  for (const [a, b] of shape.edges) {
    const [f, g] = between.get(`${a}-${b}`)!, from = shape.normals[f], to = shape.normals[g]
    const dirs = arc(from, to, stepsFor(from, to))
    for (let i = 0; i + 1 < dirs.length; i++) {
      triangle([{ at: inner[a], dir: dirs[i] }, { at: inner[b], dir: dirs[i] }, { at: inner[b], dir: dirs[i + 1] }])
      triangle([{ at: inner[a], dir: dirs[i] }, { at: inner[b], dir: dirs[i + 1] }, { at: inner[a], dir: dirs[i + 1] }])
    }
    // Only the real edges glow: the coin's rim is 20 facets 18° apart.
    if (from.angleTo(to) < Math.PI / 6) continue
    const top = from.clone().add(to).normalize().multiplyScalar(radius * 1.03)
    crest.push(inner[a].x + top.x, inner[a].y + top.y, inner[a].z + top.z, inner[b].x + top.x, inner[b].y + top.y, inner[b].z + top.z)
  }
  shape.vertices.forEach((vertex, v) => {
    // The faces around the corner, in order; between each pair, the end of that edge's strip.
    const axis = vertex.clone().normalize(), u = shape.normals[around[v][0]].clone().addScaledVector(axis, -shape.normals[around[v][0]].dot(axis)).normalize(), w = axis.clone().cross(u)
    const ring = [...around[v]].sort((f, g) => Math.atan2(shape.normals[f].dot(w), shape.normals[f].dot(u)) - Math.atan2(shape.normals[g].dot(w), shape.normals[g].dot(u)))
    const middle = ring.reduce((sum, f) => sum.add(shape.normals[f]), new Vector3()).normalize()
    ring.forEach((f, i) => {
      const from = shape.normals[f], to = shape.normals[ring[(i + 1) % ring.length]], dirs = arc(from, to, stepsFor(from, to))
      for (let k = 0; k + 1 < dirs.length; k++) triangle([{ at: inner[v], dir: middle }, { at: inner[v], dir: dirs[k] }, { at: inner[v], dir: dirs[k + 1] }])
    })
  })

  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new Float32BufferAttribute(positions, 3))
  geometry.setAttribute('normal', new Float32BufferAttribute(normals, 3))
  geometry.setAttribute('uv', new Float32BufferAttribute(uvs, 2))
  const texture = new CanvasTexture(canvas); texture.colorSpace = SRGBColorSpace; texture.anisotropy = 4
  return { geometry, texture, crests: new BufferGeometry().setAttribute('position', new Float32BufferAttribute(crest, 3)) }
}

type Write = (text: string, x: number, y: number, size: number, style: string) => void
/** A canvas drawn at `scale` pixels per metre with the origin in the middle and y up, as a texture. `write` puts
 *  upright text at a point of it. */
function drawn(width: number, height: number, scale: number, paint: (context: CanvasRenderingContext2D, write: Write) => void): CanvasTexture {
  const canvas = document.createElement('canvas'); canvas.width = Math.round(width * scale); canvas.height = Math.round(height * scale)
  const context = canvas.getContext('2d')
  if (context) {
    const place = () => { context.setTransform(scale, 0, 0, -scale, canvas.width / 2, canvas.height / 2) }
    place()
    paint(context, (text, x, y, size, style) => {
      context.setTransform(1, 0, 0, 1, 0, 0)
      context.font = `600 ${size * scale}px "SF Mono", ui-monospace, Menlo, monospace`; context.textAlign = 'center'; context.textBaseline = 'middle'; context.fillStyle = style
      context.fillText(text, canvas.width / 2 + x * scale, canvas.height / 2 - y * scale + size * scale * 0.04)
      place()
    })
  }
  const texture = new CanvasTexture(canvas); texture.colorSpace = SRGBColorSpace; texture.anisotropy = 8
  return texture
}
const lines = (context: CanvasRenderingContext2D, width: number, style: string, points: number[][]) => {
  context.lineWidth = width; context.strokeStyle = style; context.beginPath()
  for (const [x0, y0, x1, y1] of points) { context.moveTo(x0, y0); context.lineTo(x1, y1) }
  context.stroke()
}
const rounded = (context: CanvasRenderingContext2D, x: number, y: number, radius: number) => {
  context.beginPath(); context.roundRect(-x, -y, x * 2, y * 2, radius)
}

/**
 * The floor's light, a mask the line colour tints: a faint pool, a faint grid and one rail following the floor's rounded
 * edge (the wheel is its own piece: `wheelLight`). Black where nothing glows: this is an emissive map, which reads
 * the picture's colour and not its alpha, so the light has to fade into black. (On a cleared canvas every faint stroke
 * is full white underneath, and the pool was a hard-edged disc cut off by the floor's sides.)
 */
function floorLight(x: number, y: number, corner: number): CanvasTexture {
  return drawn(x * 2, y * 2, 9000, context => {
    context.fillStyle = BLACK; context.fillRect(-x, -y, x * 2, y * 2)
    const pool = context.createRadialGradient(0, 0, 0, 0, 0, x)
    pool.addColorStop(0, mask(0.1)); pool.addColorStop(1, mask(0))
    context.fillStyle = pool; context.fillRect(-x, -y, x * 2, y * 2)
    const fine: number[][] = []
    for (let i = -14; i <= 14; i++) { const at = i * 0.005; if (Math.abs(at) < x) fine.push([at, -y, at, y]); if (Math.abs(at) < y) fine.push([-x, at, x, at]) }
    lines(context, 0.0001, mask(0.07), fine)
    context.lineWidth = 0.00022; context.strokeStyle = mask(0.55); rounded(context, x - 0.003, y - 0.003, Math.max(0.001, corner - 0.003)); context.stroke()
  })
}

/** The wheel in the middle of the table, on its own so that it can turn: twenty-four pockets, by turns accent and line,
 *  around a compass. Two masks: the line colour's part (`accent` false) and the accent's; added to the floor's light. */
function wheelLight(size: number, accent: boolean): CanvasTexture {
  /** The style for a part of colour `mine` (true: accent), or null when that part is the other mask's. */
  const ink = (mine: boolean, alpha: number) => mine === accent ? mask(alpha) : null
  return drawn(size, size, 9000, context => {
    context.clearRect(-size / 2, -size / 2, size, size)
    const fill = (style: string | null) => { if (style) { context.fillStyle = style; context.fill() } }
    const stroke = (style: string | null) => { if (style) { context.strokeStyle = style; context.stroke() } }
    // The wheel.
    const outer = 0.0185, inside = 0.0128, pockets = 24
    for (let i = 0; i < pockets; i++) {
      const from = (i - 0.5) * 2 * Math.PI / pockets, to = (i + 0.5) * 2 * Math.PI / pockets
      context.beginPath(); context.arc(0, 0, outer, from, to); context.arc(0, 0, inside, to, from, true); context.closePath()
      fill(i % 2 ? ink(true, 0.36) : ink(false, 0.13))
      context.lineWidth = 0.00012; stroke(ink(false, 0.55))
    }
    for (const [radius, width, alpha] of [[outer, 0.00035, 0.95], [inside, 0.00022, 0.7], [outer + 0.0016, 0.00012, 0.4], [0.0062, 0.00016, 0.5]]) {
      context.lineWidth = width; context.beginPath(); context.arc(0, 0, radius, 0, 2 * Math.PI); stroke(ink(false, alpha))
    }
    // The compass in its hub: eight points, the four main ones long and in the accent.
    for (let i = 0; i < 8; i++) {
      const a = i * Math.PI / 4, long = i % 2 === 0, reach = long ? 0.0112 : 0.0078, half = long ? 0.0014 : 0.001
      context.beginPath(); context.moveTo(Math.cos(a) * reach, Math.sin(a) * reach)
      context.lineTo(Math.cos(a + Math.PI / 2) * half, Math.sin(a + Math.PI / 2) * half); context.lineTo(Math.cos(a - Math.PI / 2) * half, Math.sin(a - Math.PI / 2) * half); context.closePath()
      fill(long ? ink(true, 0.85) : ink(false, 0.55))
    }
    // The hub: cut out, then ringed in the accent.
    context.save(); context.globalCompositeOperation = 'destination-out'
    context.beginPath(); context.arc(0, 0, 0.0016, 0, 2 * Math.PI); context.fillStyle = mask(1); context.fill(); context.restore()
    context.lineWidth = 0.0002; stroke(ink(true, 0.9))
  })
}

/** The ground the box is carried over: a wide grid in the line colour that fades out. It stays put, so the box is seen to move. */
function ground(): Mesh<PlaneGeometry, MeshBasicMaterial> {
  const size = 0.8
  const texture = drawn(size, size, 1400, context => {
    context.clearRect(-size / 2, -size / 2, size, size)
    const rules: number[][] = []
    for (let i = -20; i <= 20; i++) rules.push([i * 0.02, -size / 2, i * 0.02, size / 2], [-size / 2, i * 0.02, size / 2, i * 0.02])
    lines(context, 0.0008, mask(0.75), rules)
    // Fade out: rub the grid away, a little in the middle and all of it a little past the box (0.07 m half-width), so
    // it ends inside the slab the stage stands on instead of running on to the canvas's edge (bench-lab-polish).
    const fade = context.createRadialGradient(0, 0, 0.04, 0, 0, 0.095)
    fade.addColorStop(0, mask(0.3)); fade.addColorStop(1, mask(1))
    context.globalCompositeOperation = 'destination-out'
    context.fillStyle = fade; context.fillRect(-size / 2, -size / 2, size, size)
    context.globalCompositeOperation = 'source-over'
  })
  const mesh = new Mesh(new PlaneGeometry(size, size), new MeshBasicMaterial({ map: texture, transparent: true, depthWrite: false }))
  mesh.position.z = -0.02
  return mesh
}

/** The box's outline seen from above, `out` metres outside the walls: a rectangle with its corners rounded. */
function outline(out: number): [number, number][] {
  const { half, corner } = BOX, cx = half.x - corner, cy = half.y - corner, radius = corner + out, points: [number, number][] = []
  ;[[cx, cy], [-cx, cy], [-cx, -cy], [cx, -cy]].forEach(([x, y], quarter) => {
    for (let i = 0; i <= 12; i++) { const a = (quarter + i / 12) * Math.PI / 2; points.push([x + Math.cos(a) * radius, y + Math.sin(a) * radius]) }
  })
  return points
}
/** The band between two outlines (each at its own height): a wall, a slope, or a flat ring. `v` runs from the first to the second. */
function band(from: [number, number][], low: number, to: [number, number][], high: number): BufferGeometry {
  const positions: number[] = [], uvs: number[] = [], n = from.length
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n, a = [...from[i], low], b = [...from[j], low], c = [...to[j], high], d = [...to[i], high]
    positions.push(...a, ...b, ...c, ...a, ...c, ...d)
    uvs.push(i / n, 0, (i + 1) / n, 0, (i + 1) / n, 1, i / n, 0, (i + 1) / n, 1, i / n, 1)
  }
  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new Float32BufferAttribute(positions, 3)); geometry.setAttribute('uv', new Float32BufferAttribute(uvs, 2))
  geometry.computeVertexNormals()
  return geometry
}

/**
 * A ruler round the box: a mark every 2 mm on the straights (every fifth one long, counted from the middle of each
 * side) and the same spacing round the corners, each from `near` to `far` metres outside the walls (negative: inside,
 * on the floor), at height `z`.
 * Returns the short marks and the long ones.
 */
function ruler(near: number, far: number, long: number, z: number): { short: BufferGeometry; tall: BufferGeometry } {
  const { half, corner } = BOX, cx = half.x - corner, cy = half.y - corner, step = 0.002, thick = 0.0003
  const short: number[] = [], tall: number[] = []
  /** One mark at wall point (x, y), pointing out along (nx, ny). */
  const mark = (x: number, y: number, nx: number, ny: number, major: boolean) => {
    const into = major ? tall : short, end = major ? long : far, tx = -ny * thick / 2, ty = nx * thick / 2
    const a = [x + nx * near - tx, y + ny * near - ty, z], b = [x + nx * near + tx, y + ny * near + ty, z]
    const c = [x + nx * end + tx, y + ny * end + ty, z], d = [x + nx * end - tx, y + ny * end - ty, z]
    into.push(...a, ...b, ...c, ...a, ...c, ...d)
  }
  for (const side of [-1, 1]) {
    for (let k = -Math.floor(cx / step); k * step <= cx + 1e-9; k++) mark(k * step, side * half.y, 0, side, k % 5 === 0)
    for (let k = -Math.floor(cy / step); k * step <= cy + 1e-9; k++) mark(side * half.x, k * step, side, 0, k % 5 === 0)
  }
  const turns = Math.round(corner * Math.PI / 2 / step)
  for (const sx of [-1, 1]) for (const sy of [-1, 1]) for (let k = 1; k < turns; k++) {
    const a = k / turns * Math.PI / 2, nx = sx * Math.cos(a), ny = sy * Math.sin(a)
    mark(sx * cx + nx * corner, sy * cy + ny * corner, nx, ny, false)
  }
  const made = (points: number[]) => new BufferGeometry().setAttribute('position', new Float32BufferAttribute(points, 3))
  return { short: made(short), tall: made(tall) }
}

/** The box, rounded like what is in it: a lit floor, the bevel around it, glass sides that brighten towards a
 *  frame, and a line of light round the floor and round the rim. Its colours are set by the `paints` it adds. */
function arena(look: BoxLook, paints: Paint[]): Group {
  const { half, rim, bevel, corner } = BOX, group = new Group()
  const inner = { x: half.x - bevel, y: half.y - bevel }, wall = outline(0), foot = outline(-bevel)
  const ground = new ShapeGeometry(new Outline(foot.map(([x, y]) => new Vector2(x, y))), 1)
  const uv = ground.getAttribute('uv'), at = ground.getAttribute('position')
  for (let i = 0; i < uv.count; i++) uv.setXY(i, at.getX(i) / (inner.x * 2) + 0.5, at.getY(i) / (inner.y * 2) + 0.5)
  /** A surface of the box, in its material's own colour (materials.ts), under the film curve like the gems. */
  const solid = ([color, roughness, metalness]: [number, number, number], extra: ConstructorParameters<typeof MeshStandardMaterial>[0] = {}) =>
    new MeshStandardMaterial({ color, roughness, metalness, ...extra })
  const floorMaterial = solid(look.floor, { emissiveMap: floorLight(inner.x, inner.y, corner - bevel), emissiveIntensity: 0.7 })
  paints.push(field => { floorMaterial.emissive.set(field.line) })
  const floor = new Mesh(ground, floorMaterial)
  floor.receiveShadow = true
  const bevelled = new Mesh(band(foot, 0, wall, bevel), solid(look.bevel, { side: DoubleSide })); bevelled.receiveShadow = true

  // Glass: clear at the bevel, brighter towards the rim, with faint scan lines.
  const sheet = document.createElement('canvas'); sheet.width = 4; sheet.height = 128
  const paint = sheet.getContext('2d')
  if (paint) for (let row = 0; row < 128; row++) { paint.fillStyle = mask(0.012 + 0.15 * (1 - row / 127) ** 2.2 + (row % 6 === 0 ? 0.02 : 0)); paint.fillRect(0, row, 4, 1) }
  // A box of anything else has solid sides.
  let sides: Material
  if (look.wall === 'glass') {
    const glass = new MeshBasicMaterial({ map: new CanvasTexture(sheet), transparent: true, side: DoubleSide, depthWrite: false })
    paints.push(field => { glass.color.set(field.line) })
    sides = glass
  } else sides = solid(look.wall, { side: DoubleSide })
  const walls = new Mesh(band(wall, bevel, wall, rim), sides)
  if (look.wall !== 'glass') walls.receiveShadow = true

  // The frame round the top, and light with some body to it (a line is one pixel whatever the zoom).
  const light = (gain: number, accent = false) => {
    const material = new MeshBasicMaterial({ toneMapped: false, side: DoubleSide })
    paints.push(field => { material.color.copy(lit(field, accent ? field.accent : field.line, gain)) })
    return material
  }
  const frame = solid(look.frame, { side: DoubleSide })
  const wide = 0.006, edge = outline(wide)
  group.add(floor, bevelled, walls,
    new Mesh(band(outline(0.0009), rim, edge, rim), frame), new Mesh(band(edge, rim, edge, rim - 0.004), frame),
    new Mesh(band(wall, rim + 0.0002, outline(0.0008), rim + 0.0002), light(1.15)),
    new Mesh(band(outline(-bevel - 0.0004), 0.0003, foot, 0.0003), light(0.8)),
    new Mesh(band(outline(-0.0003), bevel, wall, bevel), light(0.4)),
    new Mesh(band(edge, rim + 0.0001, outline(wide + 0.0004), rim + 0.0001), light(0.4)))
  // A ruler round the edge of the table, between the floor's edge and its rail (the frame is glass: nothing on it).
  const marks = ruler(-bevel - 0.001, -bevel - 0.002, -bevel - 0.003, 0.0004)
  group.add(new Mesh(marks.short, light(0.7)), new Mesh(marks.tall, light(1.25)))
  // The accent where the frame turns.
  const accent = light(0.95, true)
  for (const sx of [-1, 1]) for (const sy of [-1, 1]) {
    const cap = new Mesh(new BoxGeometry(0.0034, 0.0012, 0.0006), accent), reach = (corner + wide / 2 + 0.0004) * Math.SQRT1_2
    cap.position.set(sx * (half.x - corner + reach), sy * (half.y - corner + reach), rim + 0.0004); cap.rotation.z = -sx * sy * Math.PI / 4
    group.add(cap)
  }
  return group
}

/** The room each renderer's table reflects: always the same one, so it is made once and stays with the renderer (it outlives
 *  the view, core/keptRenderer.ts). */
const studios = new WeakMap<WebGLRenderer, Texture>()
const makeStudio = (renderer: WebGLRenderer, pmrem = new PMREMGenerator(renderer), model = new RoomEnvironment()): Texture => {
  const room = pmrem.fromScene(model, 0.04).texture
  studios.set(renderer, room)
  disposeSceneResources(model); pmrem.dispose()
  return room
}
/** Null without a GPU (tests): the scene simply has none. */
const studio = (renderer: WebGLRenderer): Texture | null => { try { return studios.get(renderer) ?? makeStudio(renderer) } catch { return null } }
/** A material as three's own passes draw it: on a shape without normals. */
const bare = (material: Material) => new Mesh(new PlaneGeometry().deleteAttribute('normal'), material)
/** The same room, its shaders compiled beside the page: waiting for them was half a second. three has no public way to its
 *  filters' materials; where these fields are missing they compile as they are used. */
async function studioReady(renderer: WebGLRenderer, view: Camera, target: WebGLRenderTarget | null): Promise<Texture | null> {
  if (studios.has(renderer)) return studio(renderer)
  const pmrem = new PMREMGenerator(renderer), model = new RoomEnvironment()
  const inside = pmrem as unknown as { _setSize?(size: number): void; _allocateTargets?(): WebGLRenderTarget; _blurMaterial?: Material; _ggxMaterial?: Material }
  inside._setSize?.(256)   // `fromScene`'s own size: it then uses these very materials
  inside._allocateTargets?.().dispose()
  const filters = [inside._blurMaterial, inside._ggxMaterial].filter((material): material is Material => !!material)
  await compileBeside(renderer, target, view, [model, ...filters.map(bare)])
  try { return makeStudio(renderer, pmrem, model) } catch { return null }
}

export function createDiceView(host: HTMLElement): DiceView | null {
  const camera = new PerspectiveCamera(FOV, 1, 0.02, 3)
  // The stage calls back while it is being built (a first size, a first look); they take effect once the table stands.
  let ready = false, width = 1, tall = 1, canvasWide = 1, canvasTall = 1, look: StageLook | null = null
  let composer: EffectComposer | null = null
  const materialsOf = (pass: Pass) => Object.values(pass).flat().filter((value): value is Material => value instanceof Material)
  /** The table has more shaders than any other view, a second's worth on a Windows laptop: they are compiled beside the page,
   *  not in its way, and the slab stands empty until they are there. */
  let gone = false
  let shaders: 'none' | 'compiling' | 'ready' = 'none'
  const compiled = (renderer: WebGLRenderer, scene: Scene, view: Camera): boolean => {
    if (shaders !== 'none') return shaders === 'ready'
    if (!renderer.compile) { shaders = 'ready'; scene.environment = studio(renderer); return true }
    shaders = 'compiling'
    const done = () => { shaders = 'ready'; if (stage && !gone) stage.requestRender() }
    const target = look?.degraded.length ? null : composer?.readBuffer ?? null   // where `draw` puts the table
    void studioReady(renderer, view, composer?.readBuffer ?? null).then(room => {
      if (gone) return
      // First the room, as what shines in the glass is part of its program.
      scene.environment = room
      // A program fits only what it was compiled for: into the composer's buffer (or the canvas), and the passes' as three draws them (`bare`),
      // away from the table's lights. The last pass sets itself up as it draws; it is one small program.
      return compileBeside(renderer, target, view, [scene, ...(composer?.passes.slice(0, -1).flatMap(materialsOf) ?? []).map(bare)])
    }).then(done, done)
    return false
  }
  const stage = createStage({
    kind: 'dice',
    host, camera,
    activity: { isActive: () => nativeBridge.isActive, subscribe: listener => nativeBridge.subscribeActivity(listener) },
    frame: () => step(),
    // The canvas runs to the edges of the page (or of the full screen), so a die that leaves the box is not cut.
    bleedTo: element => element.closest<HTMLElement>('.b-full, .ds-stage'),
    resize: (w, h, canvas) => { width = w; tall = h; canvasWide = canvas.width; canvasTall = canvas.height; if (ready) fit() },
    restyle: next => { look = next; if (ready) restyle() },
    // The passes' own materials too, so that coming back does not compile the bloom again.
    materials: () => composer?.passes.flatMap(materialsOf) ?? [],
    // Bloom in every theme (it is how the table is drawn, not a texture); plainly only while the stage is degraded.
    draw: (renderer, scene, view, current) => {
      if (!compiled(renderer, scene, view)) return
      if (!current.degraded.length && composer) composer.render()
      else { renderer.clear(); renderer.render(scene, view) }
    },
  })
  if (!stage) return null
  const { renderer, scene } = stage
  // A film curve over the whole table (the lines of light opt out: they are exact colours for the bloom).
  renderer.toneMapping = ACESFilmicToneMapping
  if (renderer.shadowMap) renderer.shadowMap.enabled = true

  const { half, rim, height } = BOX
  // Reflections for the glass: a studio room, prefiltered. Made before the first picture (`compiled`).
  scene.environmentIntensity = 0.3

  /** What sets the colours: the scene's own, and the box's (replaced with the box). */
  const paints: Paint[] = []
  let boxPaints: Paint[] = []
  let field: Field | null = null

  const sun = new DirectionalLight(WHITE, 1.4)
  // Well off the vertical: straight above, every level face would mirror it into the camera.
  sun.position.set(-0.3, 0.4, 0.6); sun.castShadow = true
  sun.shadow.mapSize.set(1024, 1024); sun.shadow.bias = -0.0005
  Object.assign(sun.shadow.camera, { left: -0.16, right: 0.16, top: 0.16, bottom: -0.16, near: 0.3, far: 1.3 })
  sun.shadow.camera.updateProjectionMatrix()
  const fill = new DirectionalLight(WHITE, 0.9); fill.position.set(0.4, -0.35, 0.3)
  const ambient = new AmbientLight(WHITE, 0.3)
  // White light touched by the line colour; the fill and the ambient in the line colour itself.
  paints.push(f => { sun.color.set(mix(WHITE, f.line, 0.15)); fill.color.set(f.line); ambient.color.set(mix(f.under, f.line, 0.5)) })
  // The box and everything in it move together over the ground; the camera and the lights stay put.
  const solids = new Group(), halos = new Group(), rig = new Group()
  let table = arena(boxLooks.glass, boxPaints)
  const pulses = Array.from({ length: WALL_PULSES }, () => new Vector3())
  const wallLight = new Mesh(band(outline(0.0008), rim + 0.0005, outline(0.0034), rim + 0.0005), new ShaderMaterial({
    uniforms: { pulses: { value: pulses }, tint: { value: new Color() } },
    transparent: true, blending: AdditiveBlending, depthWrite: false, side: DoubleSide, toneMapped: false,
    vertexShader: `
      varying vec2 rimPoint;
      void main() {
        rimPoint = position.xy;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }`,
    fragmentShader: `
      uniform vec3 pulses[${WALL_PULSES}];
      uniform vec3 tint;
      varying vec2 rimPoint;
      void main() {
        float light = 0.0;
        for (int i = 0; i < ${WALL_PULSES}; i++) {
          float d = distance(rimPoint, pulses[i].xy);
          light = max(light, pulses[i].z * (1.0 - smoothstep(0.002, 0.039, d)));
        }
        gl_FragColor = vec4(tint, light);
        #include <colorspace_fragment>
      }`,
  }))
  // A hit on a wall is an event: it flashes in 光.
  paints.push(f => { (wallLight.material.uniforms.tint.value as Color).copy(lit(f, f.accent, 1.6)) })
  wallLight.visible = false
  rig.add(table, halos, solids, wallLight)

  // Camera-aligned screen bars with real depth, so a die's silhouette can cross them a pixel at a time. Black in every
  // theme: the eye takes a black bar for a gap in the screen, and a die crossing it for a die in front of the screen.
  const bars = new Group(), barShape = new PlaneGeometry(1, 1)
  const cover = new MeshBasicMaterial({ color: BLACK, toneMapped: false })
  bars.add(new Mesh(barShape, cover), new Mesh(barShape, cover))
  bars.position.z = BAR_HEIGHT
  scene.add(bars)
  const pool = new PlaneGeometry(0.06, 0.06)
  const redLight = drawn(0.06, 0.06, 2000, context => {
    const fall = context.createRadialGradient(0, 0, 0, 0, 0, 0.03)
    fall.addColorStop(0, mask(0.6)); fall.addColorStop(0.3, mask(0.22)); fall.addColorStop(0.65, mask(0.04)); fall.addColorStop(1, mask(0))
    context.fillStyle = fall; context.fillRect(-0.03, -0.03, 0.06, 0.06)
  })
  const floorGrid = ground()
  paints.push(f => { floorGrid.material.color.set(f.line) })
  scene.add(ambient, sun, fill, floorGrid, rig)

  // Bloom, when the GPU is there; otherwise the plain render. Half resolution (design.md §3.10
  // rule 7, TASTE-308): the composer is sized to the canvas's drawing buffer and UnrealBloomPass starts its bright pass
  // and blur chain at half of what it is given, so the glow is computed on a quarter of the pixels. view.test.ts pins it.
  try {
    composer = new EffectComposer(renderer)
    composer.addPass(new RenderPass(scene, camera))
    composer.addPass(new UnrealBloomPass(new Vector2(256, 256), 0.42, 0.5, 0.9))
    composer.addPass(new OutputPass())
  } catch { composer = null }

  const fit = () => {
    const aspect = width / tall
    composer?.setSize(canvasWide, canvasTall); camera.aspect = aspect
    // The rim is the widest thing at rest: the camera is as close as keeps it in view both ways, and above the lid.
    const tan = Math.tan(FOV * Math.PI / 360)
    camera.position.set(0, 0, Math.max(height + 0.1, rim + FIT * Math.max(half.y / tan, half.x / (tan * aspect))))
    camera.up.set(0, 1, 0); camera.lookAt(0, 0, 0); camera.updateProjectionMatrix()
    const barHalfHeight = (camera.position.z - BAR_HEIGHT) * tan
    const barHalfWidth = barHalfHeight * aspect
    const offset = Math.min(barHalfWidth / 3, half.x / 3)
    bars.children.forEach((bar, i) => {
      bar.position.x = i === 0 ? -offset : offset
      // Three frames tall: the canvas is taller than the frame the camera fits (the bleed), and a bar runs through it.
      bar.scale.set(2 * barHalfWidth * BAR_WIDTH / width, 6 * barHalfHeight, 1)
    })
  }

  /** One per kind of solid on show: its geometry, glass and edge light. The coin's colours are the theme's (`coin`). */
  let made: GemLook = gemLooks.ruby
  let sets: { shape: Shape; geometry: BufferGeometry; edges: BufferGeometry; body: MeshPhysicalMaterial; line: LineBasicMaterial; lineColour: Color; coin: boolean }[] = []
  const paintCoin = (set: typeof sets[number], f: Field) => {
    set.body.color.set(f.coin); set.body.emissive.set(f.line)
    set.lineColour.copy(lit(f, f.line, 2)); set.line.color.copy(set.lineColour)
  }
  // The wheel turns while things move and coasts to a stop; rings spread from where the solids came to rest.
  // Two masks on two planes, turning together: the line colour's part and the accent's.
  const wheelSize = 0.046
  const wheelPart = (accent: boolean) => new Mesh(new PlaneGeometry(wheelSize, wheelSize), new MeshBasicMaterial({ map: wheelLight(wheelSize, accent), transparent: true, blending: AdditiveBlending, depthWrite: false }))
  const wheelLine = wheelPart(false), wheelAccent = wheelPart(true), wheel = new Group()
  const wheelBase = { line: new Color(), accent: new Color() }
  paints.push(f => { wheelBase.line.set(f.line); wheelBase.accent.set(f.accent) })
  wheel.add(wheelLine, wheelAccent)
  wheel.position.z = 0.0003
  const ringShape = new RingGeometry(0.92, 1, 48), rings = new Group()
  // The finger: a disc of light on the floor with a bright rim, in 光 (it points).
  const tip = new Group()
  const tipDisc = new MeshBasicMaterial({ transparent: true, opacity: 0.35, blending: AdditiveBlending, depthWrite: false, toneMapped: false })
  const tipRim = new MeshBasicMaterial({ transparent: true, blending: AdditiveBlending, depthWrite: false, toneMapped: false, side: DoubleSide })
  paints.push(f => { tipDisc.color.copy(lit(f, f.accent, 0.5)); tipRim.color.copy(lit(f, f.accent, 1.5)) })
  tip.add(new Mesh(new CircleGeometry(FINGER.radius, 32), tipDisc), new Mesh(new RingGeometry(FINGER.radius * 0.86, FINGER.radius, 40), tipRim))
  tip.visible = false
  rig.add(wheel, rings, tip)
  let stirred = 0, turning = 0, flare = 0
  const flareColour = new Color()
  const clock = { then: performance.now() }

  /** The theme (or the texture drawn) changed: colours only; nothing is rebuilt. */
  const restyle = () => {
    if (!look) return
    const d = look.derived, c = deriveSolid(d, look.texture)
    field = {
      line: c.line, accent: c.acid, dim: mix(c.line, d.slabBase, 0.45), under: d.slabBase,
      coin: mix(d.darkest, c.line, 0.15), bloom: !look.degraded.length && !!composer,
    }
    for (const paint of [...paints, ...boxPaints]) paint(field)
    for (const set of sets) if (set.coin) paintCoin(set, field)
  }

  /** One frame. Returns whether something is still moving (the stage then asks for another). */
  const step = (): boolean => {
    const now = performance.now(), dt = Math.min(0.05, (now - clock.then) / 1000)
    clock.then = now
    turning += (stirred * 5 - turning) * Math.min(1, dt * (stirred * 5 > turning ? 6 : 0.9))
    wheel.rotation.z -= turning * dt
    for (const pulse of pulses) pulse.z *= Math.exp(-dt / 0.095)
    wallLight.visible = pulses.some(pulse => pulse.z > 0.015)
    flare *= Math.exp(-dt / 0.35)
    const flaring = Math.min(1, flare), gain = 1 + flare * 1.6
    wheelLine.material.color.copy(wheelBase.line).multiplyScalar(0.75).lerp(flareColour, flaring).multiplyScalar(gain)
    wheelAccent.material.color.copy(wheelBase.accent).multiplyScalar(0.75).lerp(flareColour, flaring).multiplyScalar(gain)
    for (const set of sets) set.line.color.copy(set.lineColour).multiplyScalar(1 + flare * 1.4)
    for (const ring of [...rings.children] as Mesh<RingGeometry, MeshBasicMaterial>[]) {
      const age = (ring.userData.age as number) + dt / 0.7
      ring.userData.age = age
      if (age >= 1) { rings.remove(ring); ring.material.dispose(); continue }
      ring.scale.setScalar((ring.userData.from as number) + ((ring.userData.to as number) - (ring.userData.from as number)) * (1 - (1 - age) ** 3))
      ring.material.opacity = (1 - age) ** 1.5
    }
    return stirred > 0.001 || Math.abs(turning) > 0.001 || wallLight.visible || flare > 0.01 || rings.children.length > 0
  }

  ready = true
  fit()
  restyle()
  stage.requestRender()

  const drop = () => {
    for (const child of [...solids.children]) solids.remove(child)
    for (const child of [...halos.children]) { halos.remove(child); ((child as Mesh).material as MeshBasicMaterial).dispose() }
    for (const set of sets) { set.geometry.dispose(); set.edges.dispose(); set.body.emissiveMap?.dispose(); set.body.dispose(); set.line.dispose() }
    sets = []
  }

  return {
    splitDepth(enabled) { bars.visible = enabled; stage.requestRender() },
    flashWall(point, gain) {
      const nearby = pulses.find(pulse => pulse.z > 0.015 && Math.hypot(pulse.x - point.x, pulse.y - point.y) < 0.014)
      const pulse = nearby ?? pulses.reduce((weakest, current) => current.z < weakest.z ? current : weakest)
      if (gain >= pulse.z || !nearby) pulse.set(point.x, point.y, gain)
      stage.requestRender()
    },
    box(material) {
      rig.remove(table); disposeSceneResources(table)
      boxPaints = []
      table = arena(boxLooks[material], boxPaints); rig.add(table)
      if (field) for (const paint of boxPaints) paint(field)
      stage.requestRender()
    },
    show(shapes, gem) {
      drop()
      made = gemLooks[gem]
      for (const shape of shapes) {
        let set = sets.find(known => known.shape === shape)
        // A coin is the theme's dark metal, its printing in the line colour; a die is of the chosen material.
        const look = shape.kind === 'coin' ? null : made
        if (!set) {
          const { geometry, texture, crests } = build(shape, look)
          const body = new MeshPhysicalMaterial(look?.body ?? { metalness: 1, roughness: 0.24, clearcoat: 0.6, clearcoatRoughness: 0.2, envMapIntensity: 3 })
          body.emissive = new Color(WHITE); body.emissiveMap = texture; body.emissiveIntensity = look?.glow ?? 1.5
          const lineColour = look ? glow(look.edge, look.edgeGlow) : new Color()
          set = { shape, geometry, body, edges: crests, line: new LineBasicMaterial({ color: lineColour.clone(), toneMapped: false }), lineColour, coin: !look }
          if (!look && field) paintCoin(set, field)
          sets.push(set)
        }
        const mesh = new Mesh(set.geometry, set.body); mesh.castShadow = true
        const crest = new LineSegments(set.edges, set.line); crest.visible = !look || look.edgeGlow > 0
        mesh.add(crest)
        solids.add(mesh)
        // One for every solid, so that they pair up by index; hidden when the material throws no light.
        const halo = new Mesh(pool, new MeshBasicMaterial({ map: redLight, color: look ? glow(look.edge, look.halo) : new Color(), transparent: true, blending: AdditiveBlending, depthWrite: false, toneMapped: false }))
        halo.visible = !!look && look.halo > 0
        halos.add(halo)
      }
      stage.requestRender()
    },
    reveal(bodies, outcome) {
      const coins = bodies[0]?.shape.kind === 'coin', f = field
      if (!f) return
      // A crit flares in 光, a fumble in a muted line; otherwise the coin's line or the gem's own edge.
      const colour = outcome === 'crit' ? f.accent : outcome === 'fumble' ? f.dim : coins ? f.line : made.edge
      flare = outcome === 'crit' ? 1.6 : outcome === 'fumble' ? 0.4 : 1; flareColour.set(colour)
      for (const body of bodies) {
        const ring = new Mesh(ringShape, new MeshBasicMaterial({ color: lit(f, colour, 1.6), transparent: true, blending: AdditiveBlending, depthWrite: false, toneMapped: false, side: DoubleSide }))
        ring.position.set(body.p.x, body.p.y, 0.0006)
        ring.userData = { age: 0, from: body.shape.radius * 0.9, to: body.shape.radius * (outcome === 'crit' ? 3.6 : 2.4) }
        rings.add(ring)
      }
      stage.requestRender()
    },
    locate(clientX, clientY) {
      const bounds = renderer.domElement.getBoundingClientRect()
      if (!bounds.width || !bounds.height) return null
      // The ray from the camera through that pixel, taken into the box's frame and met with its floor.
      const from = camera.position.clone(), through = new Vector3((clientX - bounds.left) / bounds.width * 2 - 1, 1 - (clientY - bounds.top) / bounds.height * 2, 0.5).unproject(camera)
      rig.updateMatrixWorld(); rig.worldToLocal(from); rig.worldToLocal(through)
      const along = through.sub(from)
      if (Math.abs(along.z) < 1e-9) return null
      const at = from.addScaledVector(along, -from.z / along.z)
      return { x: at.x, y: at.y }
    },
    sync(bodies, box, stir, finger) {
      // Called every frame of the simulation: a frame is drawn only when something here moved.
      let moved = tip.visible !== !!finger || stirred !== Math.max(0, Math.min(1, stir))
      tip.visible = !!finger
      if (finger && (tip.position.x !== finger.x || tip.position.y !== finger.y)) { tip.position.set(finger.x, finger.y, 0.0007); moved = true }
      stirred = Math.max(0, Math.min(1, stir))
      bodies.forEach((body, i) => {
        const mesh = solids.children[i], halo = halos.children[i] as Mesh<PlaneGeometry, MeshBasicMaterial> | undefined
        if (mesh && (!mesh.position.equals(body.p) || !mesh.quaternion.equals(body.q))) { mesh.position.copy(body.p); mesh.quaternion.copy(body.q); moved = true }
        // The light it throws on the floor: wider and fainter the higher it is.
        if (halo) { const up = Math.max(0, body.p.z) / 0.03; halo.position.set(body.p.x, body.p.y, 0.0005); halo.scale.setScalar(1 + up * 0.5); halo.material.opacity = 0.85 / (1 + up * up) }
      })
      if (!rig.position.equals(box.offset) || !rig.quaternion.equals(box.rotation)) { rig.position.copy(box.offset); rig.quaternion.copy(box.rotation); moved = true }
      if (moved) stage.requestRender()
    },
    dispose() {
      gone = true
      // First, with everything still on it: the stage keeps the compiled programs of what it finds (core/keptRenderer.ts).
      stage.dispose()
      drop(); pool.dispose(); redLight.dispose(); ringShape.dispose()
      for (const ring of rings.children) ((ring as Mesh).material as MeshBasicMaterial).dispose()
      composer?.dispose()
    },
  }
}
