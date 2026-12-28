// WIN-PERF: shaders compiled beside the page before a view's first picture. three's own `compileAsync` waits for ever when a
// material is disposed meanwhile (its timer throws), and the view then never draws. This wait ends whatever happens: a
// material that is gone counts as compiled, and after `LIMIT` the view draws anyway, compiling what is missing on the way.
import type { Camera, Material, Object3D, WebGLRenderer, WebGLRenderTarget } from 'three'

const LIMIT = 3000, EVERY = 10

/** Compiles the materials of `things` as they are drawn into `target` (what a program writes into is part of it). Never rejects. */
export function compileBeside(renderer: WebGLRenderer, target: WebGLRenderTarget | null, camera: Camera, things: readonly Object3D[]): Promise<void> {
  const waiting = new Set<Material>(), before = renderer.getRenderTarget()
  try {
    renderer.setRenderTarget(target)
    for (const thing of things) for (const material of renderer.compile(thing, camera)) waiting.add(material)
  } catch { waiting.clear() } finally { renderer.setRenderTarget(before) }
  const compiled = (material: Material): boolean =>
    (renderer.properties.get(material) as { currentProgram?: { isReady(): boolean } }).currentProgram?.isReady() ?? true
  const until = performance.now() + LIMIT
  return new Promise(resolve => {
    const look = (): void => {
      try { for (const material of waiting) if (compiled(material)) waiting.delete(material) } catch { waiting.clear() }
      if (!waiting.size || performance.now() >= until) resolve(); else setTimeout(look, EVERY)
    }
    look()
  })
}
