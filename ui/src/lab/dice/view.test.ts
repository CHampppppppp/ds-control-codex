import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { boxLooks } from './materials'

// TASTE-306, REFIT: the theme sets the table's lines of light and accents; the gems and the boxes keep their own colours
// (materials.ts, registered in rules/ownColors.ts). The view itself holds no colour, and no background.
it('draws the dice table with no colour of its own in the view', () => {
  const source = readFileSync(join(__dirname, 'view.ts'), 'utf8')
  expect(source.match(/#[0-9a-f]{3,8}\b|0x[0-9a-f]{6}\b/gi) ?? []).toEqual([])
  expect(source).not.toMatch(/scene\.background/)
})

it('leaves the lines of light on a box to the theme', () => {
  for (const look of Object.values(boxLooks)) expect(JSON.stringify(look)).not.toMatch(/#[0-9a-f]{3,8}|line/i)
})

// REFIT: the bars of the split-depth picture are black in every theme, and the table is drawn the same in every
// texture (bloom is left out only while the stage is degraded).
it('keeps the split-depth bars black and the bloom in every theme', () => {
  const source = readFileSync(join(__dirname, 'view.ts'), 'utf8')
  expect(source).toMatch(/const cover = new MeshBasicMaterial\(\{ color: BLACK/)
  expect(source).not.toMatch(/texture === '(glow|holo)'/)
})

// TASTE-308: 光晕按半分辨率 (design.md §3.10 rule 7). The dice table's bloom is UnrealBloomPass behind an EffectComposer
// sized to the canvas; the pass starts at half of that. Pinned here so a three upgrade or a change of pass cannot lose it.
describe('the dice bloom', () => {
  it('computes the glow at half the resolution it is drawn at', async () => {
    const { UnrealBloomPass } = await import('three/examples/jsm/postprocessing/UnrealBloomPass.js')
    const { Vector2 } = await import('three')
    const bloom = new UnrealBloomPass(new Vector2(256, 256), 0.42, 0.5, 0.9)
    bloom.setSize(1600, 900)
    expect([bloom.renderTargetBright.width, bloom.renderTargetBright.height]).toEqual([800, 450])
    bloom.dispose()
  })
  it('sizes the composer to the canvas, so the half is of the canvas', () => {
    const source = readFileSync(join(__dirname, 'view.ts'), 'utf8')
    expect(source).toMatch(/composer\?\.setSize\(canvasWide, canvasTall\)/)
    expect(source).toMatch(/new UnrealBloomPass\(/)
  })
})
