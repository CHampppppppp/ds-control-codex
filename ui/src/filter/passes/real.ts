// FILTER · 真实 (2026-12-06, the maintainer: the drawing from before the theme work, TASTE-303 — not redone).
// FIX-1207 item 8 (2026-12-07, the maintainer: too pale, it wants highlights): the plastic is made smoother and given a
// room to reflect (three's own RoomEnvironment), so the key light leaves a highlight and the edges catch light.
// Not a pass over the picture: it asks the view for its realistic drawing — the model's own textured materials, four
// lights (ambient, key, fill, a blue rim from below) and filmic tone mapping. The view keeps the theme's marks: a
// selected or conflicting part still wears 光 or 警. `light` sets the exposure.
import { AmbientLight, DirectionalLight, Group, PMREMGenerator, type Texture, type WebGLRenderer } from 'three'
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js'
import type { FilterDef } from '../pipeline'

export const real: FilterDef = { id: 'real', passes: [], drawing: 'real' }

/** The exposure for a step's `light` (0…1): 0.6, the default, is 0.78 (FIX-1207 item 8; the old drawing had 0.93, too pale). */
export const realExposure = (light: number): number => 0.45 + light * 0.55

/**
 * The four lights of the old drawing, as they were (TASTE-303's predecessor): an own look of 真实, like a gem's colour,
 * not a theme colour (design.md §3.10 rule 4). Hidden until a chain asks for 真实; they light only the model's own
 * materials (the theme's materials are unlit shaders).
 */
export function createRealLights(): Group {
  const lights = new Group()
  lights.name = 'filter-real-lights'
  lights.add(new AmbientLight('#d7d5d0', 0.18))
  for (const [color, intensity, x, y, z] of [['#fffdf8', 3.1, -0.33, 0.34, 0.56], ['#d4d8e0', 0.72, 0.36, 0.08, 0.42], ['#4b68c8', 0.28, 0.16, -0.3, 0.24]] as const) {
    const light = new DirectionalLight(color, intensity)
    light.position.set(x, y, z)
    lights.add(light)
  }
  lights.visible = false
  return lights
}

/** The plastic in 真实: roughness (times the model's own roughness map) and how strongly it reflects the room. */
export const REAL_SURFACE = { roughness: 0.35, reflection: 0.5 } as const

/** The room 真实's plastic reflects: three's neutral studio room, prefiltered once for the renderer. */
export function createRealEnvironment(renderer: WebGLRenderer): Texture {
  const pmrem = new PMREMGenerator(renderer)
  const room = new RoomEnvironment()
  const texture = pmrem.fromScene(room, 0.04).texture
  room.dispose()
  pmrem.dispose()
  return texture
}
