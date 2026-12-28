import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { Camera, Mesh, MeshBasicMaterial, type Material, type WebGLRenderer } from 'three'
import { compileBeside } from './compileBeside'

const slow = (ready: () => boolean) => {
  const programs = new Map<Material, { currentProgram?: { isReady(): boolean } }>()
  const renderer = {
    getRenderTarget: () => null, setRenderTarget: vi.fn(),
    compile: (thing: Mesh) => { programs.set(thing.material as Material, { currentProgram: { isReady: ready } }); return new Set([thing.material]) },
    properties: { get: (material: Material) => programs.get(material) ?? {} },
  } as unknown as WebGLRenderer
  return { renderer, dispose: (material: Material) => programs.delete(material) }
}
const settled = (wait: Promise<void>) => { const state = { done: false }; void wait.then(() => { state.done = true }); return state }

beforeEach(() => { vi.useFakeTimers() })
afterEach(() => { vi.useRealTimers() })

it('waits for the programs, and a material disposed meanwhile does not hold it', async () => {
  let ready = false
  const { renderer, dispose } = slow(() => ready), kept = new Mesh(undefined, new MeshBasicMaterial()), gone = new Mesh(undefined, new MeshBasicMaterial())
  const wait = settled(compileBeside(renderer, null, new Camera(), [kept, gone]))
  dispose(gone.material)
  await vi.advanceTimersByTimeAsync(1000)
  expect(wait.done).toBe(false)
  ready = true
  await vi.advanceTimersByTimeAsync(20)
  expect(wait.done).toBe(true)
})

it('ends after a while when a program never says it is ready', async () => {
  const wait = settled(compileBeside(slow(() => false).renderer, null, new Camera(), [new Mesh(undefined, new MeshBasicMaterial())]))
  await vi.advanceTimersByTimeAsync(2900)
  expect(wait.done).toBe(false)
  await vi.advanceTimersByTimeAsync(200)
  expect(wait.done).toBe(true)
})
