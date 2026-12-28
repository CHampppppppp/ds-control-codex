// WIN-PERF: a WebGL context outlives its stage. A page turn takes a 3D page away and brings another; making a context
// and compiling the same shaders again froze the window each time (some 200 ms on a Windows laptop), and dropping the
// old context took its share. So a stage that ends leaves its renderer here, empty and one pixel large, and the next stage
// starts with it. No page has more than two stages (the lab: the drawing and the dice), so no more are kept.
import { NoToneMapping, type Material, type Object3D, type WebGLRenderer } from 'three'
import { disposeSceneResources } from './sceneTeardown'

const LIMIT = 2
const waiting: WebGLRenderer[] = []
/** What each has drawn so far: a view gets the one that has its shaders. */
const drawn = new WeakMap<WebGLRenderer, Set<string>>()
/** three deletes a program with its last material, so one material of each program is never disposed. */
const compiled = new WeakMap<WebGLRenderer, Map<string, Material>>()

/** A kept renderer for a `kind` of view, as new; null when there is none (one whose context was lost meanwhile is let go). */
export function takeRenderer(kind: string): WebGLRenderer | null {
  const at = waiting.findIndex(each => drawn.get(each)?.has(kind))
  const renderer = waiting.splice(Math.max(at, 0), 1)[0]
  if (!renderer) return null
  if (renderer.getContext().isContextLost()) { renderer.dispose(); return takeRenderer(kind) }
  renderer.setRenderTarget(null)
  renderer.setScissorTest(false)
  renderer.toneMapping = NoToneMapping
  renderer.toneMappingExposure = 1
  renderer.shadowMap.enabled = false
  renderer.resetState()
  return renderer
}

/** Empties `renderer` of its scene, a `kind` of view, and keeps it. `materials`: those of the stage that may hang on nothing just now.
 *  False: enough are kept already, or this one cannot be; it still has everything. */
export function keepRenderer(kind: string, renderer: WebGLRenderer, scene: Object3D, materials: Iterable<Material> = []): boolean {
  if (waiting.length >= LIMIT || renderer.getContext().isContextLost()) return false
  let programs = compiled.get(renderer)
  if (!programs) compiled.set(renderer, programs = new Map())
  const known = programs
  const keep = (material: Material): boolean => {
    const used = (renderer.properties.get(material) as { programs?: Map<string, unknown> }).programs
    if (!used) return false
    const fresh = [...used.keys()].filter(key => !known.has(key))
    for (const key of fresh) known.set(key, material)
    // Its owner disposes it too, after the stage: from now on that does nothing.
    if (fresh.length) material.dispose = () => undefined
    return fresh.length > 0
  }
  for (const material of materials) keep(material)
  disposeSceneResources(scene, keep)
  scene.clear()
  const canvas = renderer.domElement
  canvas.remove()
  canvas.removeAttribute('style'); canvas.removeAttribute('class')
  renderer.setPixelRatio(1)
  renderer.setSize(1, 1, false)
  drawn.set(renderer, (drawn.get(renderer) ?? new Set()).add(kind))
  waiting.push(renderer)
  return true
}
