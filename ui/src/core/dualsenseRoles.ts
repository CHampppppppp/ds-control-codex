// TASTE-303: which plastic each vertex of the DualSense model is — the white shell, the dark inner parts, or the light
// bar. The model paints these on its textures; the stage's materials draw without textures, so the roles are baked once
// (`src/preview/bake/`, `scripts/bake-dualsense-roles.mjs`) into `dualsenseRoles.json` and laid onto the geometry as the
// `dsRole` attribute at load. The attribute survives the split into parts (attributes are copied as they are).
import type { BufferGeometry } from 'three'
import { BufferAttribute } from 'three'
import baked from './dualsenseRoles.json'

export const ROLE = { shell: 0, core: 1, lightBar: 2 } as const
export const ROLE_ATTRIBUTE = 'dsRole'

/** Run-length text: `value×count` pairs joined by commas, e.g. `0x120,1x8`. */
export function encodeRoles(roles: ArrayLike<number>): string {
  const runs: string[] = []
  for (let i = 0; i < roles.length;) {
    let j = i
    while (j < roles.length && roles[j] === roles[i]) j++
    runs.push(`${roles[i]}x${j - i}`)
    i = j
  }
  return runs.join(',')
}

export function decodeRoles(text: string, count: number): Float32Array | null {
  const out = new Float32Array(count)
  let at = 0
  for (const run of text ? text.split(',') : []) {
    const [value, length] = run.split('x').map(Number)
    if (!Number.isFinite(value) || !Number.isFinite(length) || at + length > count) return null
    out.fill(value, at, at + length)
    at += length
  }
  return at === count ? out : null
}

export interface BakedRoles {
  /** SHA-256 of the GLB these roles were baked from (vite.config.ts `modelHash`). */
  model: string
  meshes: { name: string; material: string; count: number; roles: string }[]
}

export const bakedRoles = baked as BakedRoles

/**
 * Lays the baked roles onto the model's source meshes, in load order. A mesh whose vertex count does not match is left
 * without the attribute (it then draws as shell) and reported, so a different model degrades instead of breaking.
 */
export function applyRoles(geometries: BufferGeometry[], roles: BakedRoles = bakedRoles): number {
  let applied = 0
  geometries.forEach((geometry, i) => {
    const entry = roles.meshes[i], count = geometry.getAttribute('position')?.count ?? 0
    const values = entry && entry.count === count ? decodeRoles(entry.roles, count) : null
    if (!values) return
    geometry.setAttribute(ROLE_ATTRIBUTE, new BufferAttribute(values, 1))
    applied++
  })
  return applied
}
