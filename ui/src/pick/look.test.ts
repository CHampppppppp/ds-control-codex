import { expect, it } from 'vitest'
import { contrast, distance } from '../theme/color'
import { derive } from '../theme/model'
import { presetById, presets } from '../theme/presets'
import { islandLook } from './look'

const red = '#f84b4b', blue = '#4b6bfb', accents = [red, blue]

it('keeps both accents, the words and the key icons readable in every theme, and no icon looks like an accent', () => {
  let coloured = 0
  for (const { id, theme } of presets) {
    const { fill, text, key } = islandLook(theme, accents)
    expect(fill, id).toMatch(/^#[0-9a-f]{6}$/i)   // solid: it lies over any program
    for (const accent of accents) expect(contrast(accent, fill), id).toBeGreaterThanOrEqual(3)
    expect(contrast(text, fill), id).toBeGreaterThanOrEqual(4.5)
    if (key === text) continue
    coloured++
    expect(contrast(key, fill), id).toBeGreaterThanOrEqual(3)
    for (const accent of accents) expect(distance(key, accent), id).toBeGreaterThanOrEqual(25)
  }
  expect(coloured).toBeGreaterThanOrEqual(4)
})

it('gives way when the bar is an accent', () => {
  const sky = presetById('clearSky')!.theme, bar = derive(sky).barBase
  const { fill } = islandLook(sky, [bar])
  expect(fill).not.toBe(bar)
  expect(contrast(bar, fill)).toBeGreaterThanOrEqual(3)
})
