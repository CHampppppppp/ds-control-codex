// FIX-1207 item 7: with one filter on, the picture froze while the model side (美漫's ink) kept turning. three binds the
// copy's texture without making unit 0 active when unit 0 already holds it, which a one-pass chain leaves there every
// frame (its input is the copy), and the copy then went into whatever texture the pass left on the active unit.
// The renderer below keeps three's texture units that way; each frame the copy must land in the texture the pass reads.
import { describe, expect, it } from 'vitest'
import { Scene, OrthographicCamera, type Texture, type Vector2, type WebGLRenderer } from 'three'
import { createFilterPipeline } from './pipeline'
import { comic } from './passes/comic'
import type { Derived } from '../theme/model'

const TEXTURE0 = 0x84c0

function unitsRenderer() {
  const units = new Map<number, Texture | null>()
  let active = 0
  const copiedInto: (Texture | null | undefined)[] = [], read: unknown[] = []
  const renderer = {
    getContext: () => ({ TEXTURE0 }),
    state: { activeTexture: (slot: number) => { active = slot - TEXTURE0 } },
    getDrawingBufferSize: (into: Vector2) => into.set(8, 8),
    setRenderTarget: () => undefined,
    clear: () => undefined,
    copyFramebufferToTexture: (texture: Texture) => {
      // three's setTexture2D: switches the active unit only when unit 0 does not already hold the texture.
      if (units.get(0) !== texture) { units.set(0, texture); active = 0 }
      copiedInto.push(units.get(active))
    },
    render: (scene: Scene) => {
      const material = (scene.children[0] as { material?: { uniforms?: Record<string, { value: Texture | null }> } } | undefined)?.material
      const u = material?.uniforms
      if (!u?.tInput) return
      // A pass binds its samplers in order and leaves the last unit active.
      read.push(u.tInput.value)
      units.set(0, u.tInput.value); units.set(1, u.tSource.value); units.set(2, u.tModel.value); active = 2
    },
  }
  return { renderer: renderer as unknown as WebGLRenderer, copiedInto, read }
}

describe('the filter pipeline', () => {
  it('copies each frame into the picture the passes read, one filter on', () => {
    const { renderer, copiedInto, read } = unitsRenderer()
    const pipeline = createFilterPipeline(renderer, id => id === 'comic' ? comic : undefined)
    const derived = new Proxy({}, { get: () => '#000000' }) as Derived
    const scene = new Scene(), camera = new OrthographicCamera()
    for (let frame = 0; frame < 3; frame++) pipeline.apply([{ id: 'comic', params: {} }], { time: 0, ratio: 1, derived }, scene, camera)
    expect(read).toHaveLength(3)
    read.forEach((picture, frame) => expect(copiedInto[frame]).toBe(picture))
    pipeline.dispose()
  })
})
