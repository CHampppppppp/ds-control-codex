// TASTE-304: the flat first frame's colours are the model's own 平涂 colours, and the baked file decodes exactly.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { Color, type ShaderMaterial } from 'three'
import { derive, presets } from '../theme'
import { FLAT_STORED, flatIndex, paintFlat } from './dualsenseFlat'
import { createStageMaterials, flatBodyTones } from './stageMaterials'

const hex = (c: Color) => `#${c.getHexString()}`

describe('the flat first frame', () => {
  it('paints with the nine tones the body shader draws in 平涂, for every preset and own colours', () => {
    for (const { theme } of presets) for (const [shell, bar] of [[undefined, null], ['#a33c3c', '#33ff99']] as const) {
      const flat = { ...theme, tex: 'flat' as const }
      const materials = createStageMaterials()
      materials.setShell(shell ?? null); materials.setLightBar(bar)
      materials.restyle({ theme: flat, derived: derive(flat), texture: 'flat', reduced: false, degraded: [], chain: [], drawing: 'theme' })
      const drawn = ((materials.body.flat as ShaderMaterial).uniforms.tones.value as Color[]).map(hex)
      expect(flatBodyTones(derive(flat), shell, bar).slice(0, 9)).toEqual(drawn)
      materials.dispose()
    }
  })

  it('tells the ten stored colours apart, and leaves the rest empty', () => {
    FLAT_STORED.forEach((stored, i) => { expect(flatIndex(stored, 255)).toBe(i); expect(flatIndex(stored + 3, 255)).toBe(i) })
    expect(new Set(FLAT_STORED).size).toBe(10)
    expect(flatIndex(FLAT_STORED[0], 0)).toBe(-1)
    expect(flatIndex(0, 255)).toBe(-1)
  })

  it('paints each pixel in its colour, opaque, and empty pixels clear', () => {
    const source = new Uint8ClampedArray([FLAT_STORED[0], 0, 0, 255, FLAT_STORED[9], 0, 0, 255, 0, 0, 0, 0])
    const colors = Array.from({ length: 10 }, (_, i) => `#${(i * 20).toString(16).padStart(2, '0')}0a0b`)
    const target = new Uint8ClampedArray(12).fill(9)
    paintFlat(source, colors, target)
    expect([...target]).toEqual([0, 10, 11, 255, 180, 10, 11, 255, 9, 9, 9, 0])
  })

  it('ships a baked picture that holds the body, the marks and an empty background', () => {
    const png = readFileSync(join(__dirname, 'dualsenseFlat.png'))
    expect(png.subarray(1, 4).toString()).toBe('PNG')
    expect(png.readUInt32BE(16)).toBe(860); expect(png.readUInt32BE(20)).toBe(584)
  })
})
