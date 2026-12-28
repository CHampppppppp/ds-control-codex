import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { contrast, derive, lum, presets, type Texture, type Theme } from '../theme'
import { createStageMaterials, deriveSolid } from './stageMaterials'
import type { StageLook } from './stage'

const preset = (id: string) => presets.find(p => p.id === id)!.theme
const look = (theme: Theme, texture: Texture = theme.tex): StageLook => ({ theme, derived: derive({ ...theme, tex: texture }), texture, reduced: false, degraded: [], chain: [], drawing: 'theme' })
const solidOf = (id: string, texture?: Texture) => { const l = look(preset(id), texture); return deriveSolid(l.derived, l.texture) }

describe('deriveSolid: the guards of 3D', () => {
  it('fills a selected part with 光 only where 光 is too close to the line colour (no preset since 光网 took acid green, R3-18 B)', () => {
    expect(presets.filter(p => deriveSolid(derive(p.theme), p.theme.tex).fillLight).map(p => p.id)).toEqual([])
    const grid = preset('grid'), same = { ...grid, colors: { ...grid.colors, acid: grid.colors.slab } }
    expect(deriveSolid(derive(same), same.tex).fillLight).toBe(true)
  })

  it('stripes a conflict only where 光 is too close to 警 (混凝土)', () => {
    expect(presets.filter(p => solidOf(p.id).stripeAlert).map(p => p.id)).toEqual(['concrete'])
  })

  it('outlines a solid 警 fill only where 警 is too close to 字 (红线), in a colour that stands off 警', () => {
    expect(presets.filter(p => solidOf(p.id).alertLine).map(p => p.id)).toEqual(['redLine'])
    const red = solidOf('redLine')
    expect(red.alertLine).not.toBe(red.alert)
  })

  it('lifts the dark parts off a slab that is itself the darkest colour (混凝土), and only there', () => {
    const lifted = presets.filter(p => solidOf(p.id, 'flat').core[2] !== derive(p.theme).darkest).map(p => p.id)
    expect(lifted).toEqual(['concrete'])
  })

  it('gives 辉光 a page-coloured body on light themes and a dark one on dark themes', () => {
    const light = solidOf('clearSky', 'glow'), dark = solidOf('grid', 'glow')
    expect(lum(light.glowBody[0])).toBeGreaterThan(0.6)
    expect(lum(dark.glowBody[0])).toBeLessThan(0.1)
    expect(dark.glowBody[2]).toBe(derive(preset('grid')).darkest)
  })

  it('keeps neutral lines visible on the slab under every preset and texture', () => {
    for (const p of presets) for (const tex of ['flat', 'holo', 'glow'] as const) {
      const l = look(p.theme, tex)
      expect(contrast(deriveSolid(l.derived, tex).line, l.derived.slabBase), `${p.id} ${tex}`).toBeGreaterThan(1.4)
    }
  })

  it('keeps the slab hue in 全息 lines on a light slab instead of falling back to black (酸雨)', () => {
    const acid = solidOf('acidRain', 'holo')
    expect(acid.line).not.toBe(derive(preset('acidRain')).darkest)
    expect(acid.line).not.toBe('#000000')
  })
})

describe('createStageMaterials', () => {
  it('re-skins in place: the same material objects across every theme and texture', () => {
    const m = createStageMaterials()
    m.restyle(look(preset('clearSky')))
    const before = [m.role.shell.flat, m.role.light.holo, m.role.alert.glow, ...m.role.core.edge, m.shadow, m.depth]
    const gem = m.own('#ff2244')
    const gemMaterials = [gem.flat, gem.holo, gem.glow]
    for (const p of presets) for (const tex of ['flat', 'holo', 'glow'] as const) m.restyle(look(p.theme, tex))
    expect([m.role.shell.flat, m.role.light.holo, m.role.alert.glow, ...m.role.core.edge, m.shadow, m.depth]).toEqual(before)
    expect([gem.flat, gem.holo, gem.glow]).toEqual(gemMaterials)
    const after = [m.role.shell.flat, m.role.light.holo, m.role.alert.glow, ...m.role.core.edge, m.shadow, m.depth]
    before.forEach((material, i) => expect(after[i]).toBe(material))
  })

  it('hands each role the material of the texture drawn, with the guards applied', () => {
    const m = createStageMaterials()
    m.restyle(look(preset('fogCoast')))
    expect(m.materialFor('shell')).toBe(m.role.shell.holo)
    expect(m.materialFor('light')).toBe(m.role.light.holo)
    m.restyle(look(preset('grid')))
    expect(m.materialFor('core')).toBe(m.role.core.glow)
    expect(m.materialFor('light')).toBe(m.role.light.glow)
    const grid = preset('grid')
    m.restyle(look({ ...grid, colors: { ...grid.colors, acid: grid.colors.slab } }))
    expect(m.materialFor('light')).toBe(m.role.light.flat)
    m.restyle(look(preset('concrete')))
    expect(m.materialFor('alert')).toBe(m.role.alert.flat)
    expect(m.role.alert.flat.uniforms.stripes.value).toBe(1)
    m.restyle(look(preset('redLine')))
    expect(m.role.alert.flat.uniforms.stripes.value).toBe(0)
    expect(m.hullFor('alert', 'core')).not.toBeNull()
    expect(m.hullFor('core', 'core')).toBeNull()
  })

  it('colours an own-coloured thing by itself, not by the theme', () => {
    const m = createStageMaterials()
    const bar = m.own('#ff2244')
    m.restyle(look(preset('grid')))
    expect('#' + bar.flat.uniforms.c0.value.getHexString()).toBe('#ff2244')
    bar.set('#22ff44')
    expect('#' + bar.flat.uniforms.c0.value.getHexString()).toBe('#22ff44')
    m.restyle(look(preset('clearSky')))
    expect('#' + bar.flat.uniforms.c0.value.getHexString()).toBe('#22ff44')
  })

  it('draws the model body by its baked roles: shell in the player\'s colour, the light bar in 光 until it has its own', () => {
    const m = createStageMaterials()
    const tones = () => (m.body.flat.uniforms.tones.value as { getHexString(): string }[]).map(c => '#' + c.getHexString())
    const grid = look(preset('grid')), sky = look(preset('clearSky'))
    m.restyle(grid)
    expect(m.bodyMaterial()).toBe(m.body.glow)
    m.restyle(sky)
    expect(m.bodyMaterial()).toBe(m.body.flat)
    expect(tones()[0]).toBe('#ffffff')
    expect(tones()[6]).toBe(sky.derived.acid)
    m.setShell('#2244AA')
    expect(tones()[0]).toBe('#2244aa')
    expect(m.colors.shell[0]).toBe('#2244aa')
    m.setLightBar('#ff2244')
    m.restyle(grid); m.restyle(sky)
    expect(tones()[6]).toBe('#ff2244')
    m.setLightBar(null)
    expect(tones()[6]).toBe(sky.derived.acid)
    m.setShell('not a colour')
    expect(tones()[0]).toBe('#ffffff')
  })

  it('outlines the shell by the player\'s shell colour, not only by white', () => {
    const m = createStageMaterials()
    const dark = look(preset('nightFlight'), 'flat')
    m.restyle(dark)
    expect(m.colors.outline).toBeNull()
    m.setShell(dark.derived.slabBase)
    expect(m.colors.outline).not.toBeNull()
  })

  it('takes every colour from the theme model: no colour literal in the factory', () => {
    const source = readFileSync(join(__dirname, 'stageMaterials.ts'), 'utf8')
    expect(source.match(/#[0-9a-f]{3,8}\b|0x[0-9a-f]{6}\b/gi) ?? []).toEqual([])
  })
})
