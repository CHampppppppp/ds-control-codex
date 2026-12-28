// AIDA's light: on the real controller it comes out of the gap down each side of the
// touchpad, never out of the pad. The model's own strip there is a hair wide at AIDA's size, so the gap is drawn wider, as a
// lamp: a bright core, and a glow that thins out over the shell. It is drawn over the model, so it looks the same in every
// texture; the glow is the maintainer's wish (2026-12-23), also where the theme itself has none.
import { BufferAttribute, BufferGeometry, Color, DoubleSide, ShaderMaterial } from 'three'

/** The gap's colour, and the colour of its glow at `strength` (0…1). */
export interface GapLight { bar: string; hue: string; strength: number }

/** The smooth line over the top of `points` ([at, value]): their upper hull, so no point's own noise shows in it. */
function envelope(points: [number, number][]): (at: number) => number {
  const hull: [number, number][] = []
  for (const point of [...points].sort((a, b) => a[0] - b[0] || a[1] - b[1])) {
    while (hull.length > 1) {
      const [a, b] = hull.slice(-2)
      if ((b[0] - a[0]) * (point[1] - a[1]) < (b[1] - a[1]) * (point[0] - a[0])) break
      hull.pop()
    }
    hull.push(point)
  }
  return at => {
    const next = Math.max(1, hull.findIndex(([x]) => x >= at)), [a, b] = [hull[next - 1], hull[next] ?? hull[next - 1]]
    return b[0] === a[0] ? Math.max(a[1], b[1]) : a[1] + (b[1] - a[1]) * (at - a[0]) / (b[0] - a[0])
  }
}

const steps = 24
/** In the model's units: half the core's width, how far the glow reaches over the shell, and how far over the pad's rim. */
const core = 0.02, reach = 0.2, rim = 0.03
/** A strip down each side of `pad` (its face towards +z, its long side along x). `place` is where a point is from the lamp: across
 *  it, and past its ends. */
export function gapGeometry(pad: BufferGeometry): BufferGeometry {
  const from = pad.getAttribute('position'), all = Array.from({ length: from.count }, (_, i) => ({ y: from.getY(i), x: Math.abs(from.getX(i)), z: from.getZ(i) }))
  // How far out the pad's edge is at each height, and how far to the front there (the pad leans). Its rounded corners are left out.
  const out = envelope(all.map(({ y, x }) => [y, x])), front = envelope(all.filter(({ y, x }) => x > out(y) * 0.97).map(({ y, z }) => [y, z]))
  const heights = all.map(({ y }) => y), low = heights.reduce((a, b) => Math.min(a, b)), tall = heights.reduce((a, b) => Math.max(a, b)) - low
  const first = low + tall * 0.12, last = low + tall * 0.88
  // Past the lamp's ends the glow goes straight on.
  const along = (line: (y: number) => number, y: number) => {
    const end = Math.min(last, Math.max(first, y)), step = (last - first) / 8, back = end === first ? first + step : last - step
    return y === end ? line(y) : line(end) + (line(end) - line(back)) / (end - back) * (y - end)
  }
  const points: number[] = [], place: number[] = [], index: number[] = []
  for (const side of [-1, 1]) for (let row = 0; row <= steps; row++) {
    const y = first - reach + (last - first + 2 * reach) * row / steps, x = along(out, y), z = along(front, y), past = Math.max(first - y, y - last), start = points.length / 3
    points.push(side * (x - rim), y, z, side * (x + 2 * core + reach), y, z)
    place.push(-rim - core, past, core + reach, past)
    if (row < steps) index.push(start, start + 1, start + 2, start + 1, start + 3, start + 2)
  }
  const gap = new BufferGeometry()
  gap.setAttribute('position', new BufferAttribute(new Float32Array(points), 3))
  gap.setAttribute('place', new BufferAttribute(new Float32Array(place), 2))
  gap.setIndex(index)
  return gap
}

const vertex = /* glsl */ `
uniform float lift; attribute vec2 place; varying vec2 at;
void main() {
  at = place;
  vec4 view = modelViewMatrix * vec4(position, 1.0);
  float size = length(modelViewMatrix[2].xyz), facing = modelViewMatrix[2].z / size;
  view.z += lift * size * clamp(facing, 0.0, 1.0);
  // Edge on and from behind nothing is seen of it: a collapsed triangle draws nothing.
  gl_Position = facing > 0.12 ? projectionMatrix * view : vec4(0.0, 0.0, 2.0, 1.0);
}`
const fragment = /* glsl */ `
uniform vec3 bar, hue; uniform float strength; varying vec2 at;
void main() {
  float far = length(vec2(at.x, max(at.y, 0.0))), edge = fwidth(far);
  float lamp = 1.0 - smoothstep(CORE - edge, CORE + edge, far);
  // The hottest part is the middle of the lamp.
  vec3 hot = mix(bar, vec3(1.0), 0.38 * strength * (1.0 - smoothstep(0.0, CORE, far)));
  // Over the pad's rim the glow is gone much sooner than over the shell.
  vec2 off = max(vec2(abs(at.x), at.y) - CORE, 0.0) / vec2(at.x < 0.0 ? RIM : REACH, REACH * 0.65);
  float glow = strength * 0.85 * pow(max(1.0 - length(off), 0.0), 2.4);
  float alpha = lamp + glow * (1.0 - lamp);
  gl_FragColor = vec4((hot * lamp + hue * glow * (1.0 - lamp)) / max(alpha, 0.001), alpha);
  #include <colorspace_fragment>
}`
/** `transparent` for its place in the drawing order: after the glowing edges, which would cover it. */
export const gapMaterial = () => new ShaderMaterial({ name: 'stage-gap', uniforms: { lift: { value: 0.09 }, bar: { value: new Color() }, hue: { value: new Color() }, strength: { value: 0 } },
  defines: { CORE: core.toFixed(3), REACH: reach.toFixed(3), RIM: rim.toFixed(3) }, vertexShader: vertex, fragmentShader: fragment, side: DoubleSide, transparent: true, depthWrite: false })
