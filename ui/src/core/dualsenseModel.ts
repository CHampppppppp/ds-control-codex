// TASTE-304: the DualSense model is fetched and parsed once per window, not once per scene. A page turn unmounts the
// keys page and its scene; coming back makes a new scene from the cached parse (a shallow clone: geometry and the
// model's own materials are shared, and the scene's part split puts new geometry on its clone's meshes, so the
// cache is never changed). Disposing a clone only frees GPU copies; three uploads them again when they are drawn.
// Callbacks, not promises: a scene made after the parse gets its copy at once, before its first frame.
import type { Group } from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'

type Waiting = { ready: (model: Group) => void; failed: () => void }
let parsed: Group | null = null
let waiting: Waiting[] | null = null

const url = () => new URL('models/DualSenseController.glb', window.location.href).href

/**
 * Hands `ready` a fresh copy of the model: now, if this window has parsed it; otherwise when the one load finishes.
 * `failed` hears a failed load (the next call tries again). Returns how to stop waiting.
 */
export function loadDualSense(ready: (model: Group) => void, failed: () => void): () => void {
  if (parsed) { ready(parsed.clone(true)); return () => {} }
  const entry: Waiting = { ready, failed }
  if (!waiting) {
    const queue: Waiting[] = waiting = []
    new GLTFLoader().load(url(), gltf => {
      parsed = gltf.scene
      if (waiting === queue) waiting = null
      for (const each of queue) each.ready(gltf.scene.clone(true))
    }, undefined, () => {
      if (waiting === queue) waiting = null
      for (const each of queue) each.failed()
    })
  }
  waiting.push(entry)
  const queue = waiting
  return () => { const at = queue.indexOf(entry); if (at >= 0) queue.splice(at, 1) }
}

/** Whether the model is already parsed: a scene made now has it before its first frame. */
export const dualSenseCached = (): boolean => parsed !== null

/** Tests: forget the parse, so each test sees its own load. */
export function forgetDualSense(): void { parsed = null; waiting = null }
