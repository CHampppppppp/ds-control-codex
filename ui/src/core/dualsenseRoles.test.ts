import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { BoxGeometry } from 'three'
import { describe, expect, it } from 'vitest'
import { applyRoles, bakedRoles, decodeRoles, encodeRoles, ROLE, ROLE_ATTRIBUTE } from './dualsenseRoles'

// TASTE-303: the controller's plastics are baked per vertex, once, instead of read from its textures at every load.
describe('baked DualSense roles', () => {
  it('round-trips through the run-length text, and refuses a text of the wrong length', () => {
    const roles = [0, 0, 0, 1, 1, 2, 0, 0]
    expect(encodeRoles(roles)).toBe('0x3,1x2,2x1,0x2')
    expect([...decodeRoles(encodeRoles(roles), roles.length)!]).toEqual(roles)
    expect(decodeRoles('0x3', 4)).toBeNull()
    expect(decodeRoles('0x5', 4)).toBeNull()
  })

  it('belongs to the model the app ships (vite.config.ts modelHash), and finds shell, dark parts and the light bar', () => {
    const config = readFileSync(join(__dirname, '../../vite.config.ts'), 'utf8')
    expect(bakedRoles.model).toBe(config.match(/modelHash = '([0-9a-f]{64})'/)![1])
    const seen = new Set<number>()
    for (const mesh of bakedRoles.meshes) decodeRoles(mesh.roles, mesh.count)!.forEach(role => seen.add(role))
    expect([...seen].sort()).toEqual([ROLE.shell, ROLE.core, ROLE.lightBar])
  })

  it('lays the attribute only on a mesh whose vertex count matches (a different model draws as shell, it does not break)', () => {
    const fits = new BoxGeometry(), other = new BoxGeometry(1, 1, 1, 2, 2, 2)
    const count = fits.getAttribute('position').count
    const roles = { model: '', meshes: [{ name: 'a', material: '1', count, roles: `1x${count}` }, { name: 'b', material: '2', count, roles: `1x${count}` }] }
    expect(applyRoles([fits, other], roles)).toBe(1)
    expect(fits.getAttribute(ROLE_ATTRIBUTE).getX(0)).toBe(ROLE.core)
    expect(other.getAttribute(ROLE_ATTRIBUTE)).toBeUndefined()
  })

  it('leaves no colour in the controller scene: it takes them all from the theme or the player', () => {
    const source = readFileSync(join(__dirname, '../components/DualSenseScene.tsx'), 'utf8')
    expect(source.match(/#[0-9a-f]{3,8}\b|0x[0-9a-f]{6}\b/gi) ?? []).toEqual([])
  })
})
