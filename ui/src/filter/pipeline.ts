// FILTER: the pipeline a stage runs its chain through.
//
// How a frame goes when the chain is not empty:
//   1. the stage draws the scene onto its canvas exactly as it does without filters (the theme's own drawing);
//   2. the canvas is copied into a texture — the picture each filter takes, byte for byte what the screen would show;
//   3. each step runs its passes, one full-screen triangle each, between two render targets;
//   4. the last pass writes the canvas.
// With an empty chain none of this runs: the stage draws and stops, so nothing differs from a stage without filters.
//
// The space all passes work in is the canvas's own: sRGB-encoded, premultiplied alpha (the canvas is transparent; the
// slab shows through). Passes write raw values (no colour-space include), so an identity pass changes no byte.
// The colours a filter may use are the theme's derived ones (`look.derived`), as sRGB numbers; no filter has a colour
// of its own and none knows a theme.
import {
  BufferAttribute, BufferGeometry, Color, DoubleSide, FramebufferTexture, LinearFilter, Mesh, NearestFilter, NoBlending, OrthographicCamera,
  RGBAFormat, Scene, ShaderMaterial, UnsignedByteType, Vector2, Vector3, WebGLRenderTarget,
  type Camera, type Texture, type WebGLRenderer,
} from 'three'
import type { Derived } from '../theme/model'
import { DEPTH_LAYER } from '../core/stageMaterials'
import { paramOf, type Chain, type FilterId, type FilterStep } from './model'

/** What a pass may read besides the picture. */
export interface PassContext {
  /** Device pixels of the canvas. */
  size: Vector2
  /** Seconds; frozen at 0 under reduced motion. */
  time: number
  /** Device pixels per CSS pixel: a filter's sizes are in CSS pixels, so a block is as big on every screen. */
  ratio: number
  derived: Derived
}

/** One full-screen pass. Its fragment shader gets the shared header ({@link header}) and writes `gl_FragColor`. */
export interface FilterPass {
  fragment: string
  /** The pass's own uniforms (name → initial value), set again each frame by `update`. */
  uniforms?: Record<string, unknown>
  update?: (uniforms: Record<string, { value: unknown }>, step: FilterStep, context: PassContext) => void
}

/**
 * One filter: a single algorithm (brief §2.1), as one or more passes over the picture. `model` is the optional side
 * that looks at the scene itself (the brief's 「模型一侧的钩子」): it is handed the scene and draws an extra buffer the
 * passes read as `tModel` (normals, depth, a voxelised copy…). Step 2 fills it in.
 */
export interface FilterDef {
  id: FilterId
  passes: FilterPass[]
  /**
   * The model side: `normal` draws the solid body (the meshes on the stage's depth layer, as the hologram's depth pass
   * does) with its view-space normals into `tModel` — rgb the normal packed 0…1, alpha 1 where the body is and
   * {@link MODEL_MARK} where the light bar is (the baked `dsRole`): the bar is the theme's mark (光, or the player's
   * colour), so a filter that would paint over it reads `isMark(n)` and leaves it as drawn. Both are over 0.5, so
   * `n.a > 0.5` is still 「the body」. Halos, glowing edges and outlines are not in it. Drawn once a frame, whichever
   * steps ask.
   */
  model?: 'normal'
  /**
   * The other kind of model side: the filter asks the view to draw its model another way, before any pass (真实: the
   * model's own textures and lights). A view that has no such drawing ignores it. Where it stands in the chain does not
   * matter: it changes the drawing, and every pass works on the picture after it.
   */
  drawing?: 'real'
  /** Whether the picture changes with time alone (a flicker): the stage keeps drawing while it is in the chain. */
  animated?: boolean
}

/**
 * The header every pass starts from. The picture is `tInput` (the previous pass's output; the drawn scene for the first
 * pass), `tSource` is always the drawn scene. Colours are the theme's, sRGB.
 */
export const header = /* glsl */ `
uniform sampler2D tInput;
uniform sampler2D tSource;
uniform vec2 uSize;
uniform sampler2D tModel;
uniform float uTime, uRatio;
uniform vec3 uPaper, uInk, uSlab, uAcid, uAlert, uDarkest, uLightest, uSlabBase, uOnSlab;
varying vec2 vUv;
vec4 unpremul(vec4 c) { return c.a > 0.0 ? vec4(c.rgb / c.a, c.a) : vec4(0.0); }
vec4 premul(vec4 c) { return vec4(c.rgb * c.a, c.a); }
float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
bool isMark(vec4 n) { return n.a > 0.5 && n.a < 0.8; }
`

/** `tModel`'s alpha on the light bar (see {@link FilterDef.model}). */
export const MODEL_MARK = 0.6

/** The model side's drawing: the view-space normal (turned to face the camera on a back face) and the body/mark alpha. */
const modelVertex = /* glsl */ `
attribute float dsRole;
varying vec3 vN; varying float vRole;
void main() {
  vN = normalize(normalMatrix * normal);
  vRole = dsRole;
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
}
`
const modelFragment = /* glsl */ `
varying vec3 vN; varying float vRole;
void main() {
  vec3 n = normalize(vN) * (gl_FrontFacing ? 1.0 : -1.0);
  gl_FragColor = vec4(n * 0.5 + 0.5, vRole > 1.5 ? ${MODEL_MARK.toFixed(2)} : 1.0);
}
`

const vertex = /* glsl */ `
varying vec2 vUv;
void main() { vUv = position.xy * 0.5 + 0.5; gl_Position = vec4(position.xy, 0.0, 1.0); }
`

/** The colours of `derived` as sRGB numbers (no conversion to the linear working space: the passes work in sRGB). */
const srgb = (hex: string, into: Vector3): Vector3 => {
  const n = parseInt(hex.slice(1, 7), 16)
  return into.set(((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255)
}
const palette = { uPaper: 'paper', uInk: 'ink', uSlab: 'slab', uAcid: 'acid', uAlert: 'alert', uDarkest: 'darkest', uLightest: 'lightest', uSlabBase: 'slabBase', uOnSlab: 'onSlab' } as const

export interface FilterPipeline {
  /**
   * Lays `chain` over what is on the canvas now. `defs` resolves a step to its algorithm; a step it does not know is
   * skipped. Returns whether anything was drawn (false for a chain with nothing to run: the canvas is untouched).
   */
  apply(chain: Chain, context: Omit<PassContext, 'size'>, scene: Scene, camera: Camera): boolean
  dispose(): void
}

export function createFilterPipeline(renderer: WebGLRenderer, defs: (id: FilterId) => FilterDef | undefined): FilterPipeline {
  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new BufferAttribute(new Float32Array([-1, -1, 0, 3, -1, 0, -1, 3, 0]), 3))
  const quad = new Mesh(geometry)
  quad.frustumCulled = false
  const quadScene = new Scene()
  quadScene.add(quad)
  const quadCamera = new OrthographicCamera(-1, 1, 1, -1, 0, 1)

  const size = new Vector2()
  let source: FramebufferTexture | null = null
  const targets: WebGLRenderTarget[] = []
  const materials = new Map<FilterPass, ShaderMaterial>()
  const normals = new ShaderMaterial({ name: 'filter-model', vertexShader: modelVertex, fragmentShader: modelFragment, side: DoubleSide, blending: NoBlending, toneMapped: false })
  let model: WebGLRenderTarget | null = null
  const modelTarget = (): WebGLRenderTarget => {
    if (!model) model = new WebGLRenderTarget(size.x, size.y, { format: RGBAFormat, type: UnsignedByteType, minFilter: NearestFilter, magFilter: NearestFilter, depthBuffer: true })
    else if (model.width !== size.x || model.height !== size.y) model.setSize(size.x, size.y)
    return model
  }

  const target = (i: number): WebGLRenderTarget => {
    let t = targets[i]
    if (!t) {
      t = new WebGLRenderTarget(size.x, size.y, { format: RGBAFormat, type: UnsignedByteType, minFilter: LinearFilter, magFilter: LinearFilter, depthBuffer: false })
      targets[i] = t
    } else if (t.width !== size.x || t.height !== size.y) t.setSize(size.x, size.y)
    return t
  }
  const sourceTexture = (): FramebufferTexture => {
    if (source && source.image.width === size.x && source.image.height === size.y) return source
    source?.dispose()
    source = new FramebufferTexture(size.x, size.y)
    source.minFilter = LinearFilter; source.magFilter = LinearFilter
    return source
  }
  const materialFor = (pass: FilterPass): ShaderMaterial => {
    let m = materials.get(pass)
    if (m) return m
    const uniforms: Record<string, { value: unknown }> = {
      tInput: { value: null }, tSource: { value: null }, tModel: { value: null }, uSize: { value: new Vector2() }, uTime: { value: 0 }, uRatio: { value: 1 },
    }
    for (const name of Object.keys(palette)) uniforms[name] = { value: new Vector3() }
    for (const [name, value] of Object.entries(pass.uniforms ?? {})) uniforms[name] = { value: value instanceof Color ? value.clone() : value }
    m = new ShaderMaterial({
      name: 'filter-pass', uniforms, vertexShader: vertex, fragmentShader: header + pass.fragment,
      blending: NoBlending, depthTest: false, depthWrite: false, transparent: false, toneMapped: false,
    })
    materials.set(pass, m)
    return m
  }

  return {
    apply(chain, partial, scene, camera) {
      const passes: { pass: FilterPass; step: FilterStep }[] = []
      let wantsModel = false
      for (const step of chain) {
        const def = defs(step.id)
        if (def?.model) wantsModel = true
        for (const pass of def?.passes ?? []) passes.push({ pass, step })
      }
      if (!passes.length) return false
      renderer.getDrawingBufferSize(size)
      size.set(Math.max(1, Math.floor(size.x)), Math.max(1, Math.floor(size.y)))
      const context: PassContext = { ...partial, size }
      const drawn = sourceTexture()
      renderer.setRenderTarget(null)
      // FIX-1207 item 7: three binds `drawn` without activeTexture when unit 0 still holds it (a one-pass chain's input
      // from the last frame), and the copy then lands in whatever texture the last pass left on the active unit. The
      // picture froze while the model side (the ink) kept moving. Unit 0 made active first, the copy goes into `drawn`.
      renderer.state.activeTexture(renderer.getContext().TEXTURE0)
      renderer.copyFramebufferToTexture(drawn)
      let modelTexture: Texture | null = null
      if (wantsModel) {
        // The model side: the body alone, its normals. Same camera (and view offset), so it lies exactly under the picture.
        const target = modelTarget(), layers = camera.layers.mask
        camera.layers.set(DEPTH_LAYER); scene.overrideMaterial = normals
        renderer.setRenderTarget(target); renderer.clear()
        renderer.render(scene, camera)
        scene.overrideMaterial = null; camera.layers.mask = layers
        modelTexture = target.texture
      }
      let input: Texture = drawn
      passes.forEach(({ pass, step }, i) => {
        const m = materialFor(pass)
        const u = m.uniforms as Record<string, { value: unknown }>
        u.tInput.value = input; u.tSource.value = drawn; u.tModel.value = modelTexture
        ;(u.uSize.value as Vector2).copy(size); u.uTime.value = context.time; u.uRatio.value = context.ratio
        for (const [name, role] of Object.entries(palette)) srgb(context.derived[role], u[name].value as Vector3)
        pass.update?.(u, step, context)
        quad.material = m
        const last = i === passes.length - 1
        const out = last ? null : target(i % 2)
        renderer.setRenderTarget(out)
        renderer.render(quadScene, quadCamera)
        if (out) input = out.texture
      })
      renderer.setRenderTarget(null)
      return true
    },
    dispose() {
      geometry.dispose()
      normals.dispose()
      model?.dispose()
      source?.dispose()
      targets.forEach(t => t.dispose())
      materials.forEach(m => m.dispose())
      materials.clear()
    },
  }
}

/** Sets a float uniform from a step's number of the same name (the common case for `FilterPass.update`). */
export const fromParams = (...names: string[]) => (u: Record<string, { value: unknown }>, step: FilterStep): void => {
  for (const name of names) u[`u_${name}`].value = paramOf(step, name)
}
