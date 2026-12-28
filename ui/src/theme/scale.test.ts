// TASTE-102: the scale has one source (scale.json); the CSS is generated from it and a theme lives only on the root.
import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { repo } from '../rules/scan'
// @ts-expect-error: a plain .mjs script with no types
import { camelName, colorVariables, paths, readScale, scaleCss, scaleSwift } from '../../../scripts/gen-theme.mjs'
import { applyTheme, colorKeys, cssName, derive, presetById, presets, themeVariables } from '.'
import scale from './scale.json'

describe('the scale (design.md §3.4)', () => {
  it('holds the ladder of the design, and nothing else', () => {
    expect(Object.values(scale.text).sort((a, b) => b - a)).toEqual([76, 36, 17, 15, 13, 12])
    expect(Object.values(scale.weight)).toEqual([400, 600])
    expect(scale.space).toEqual([4, 8, 12, 16, 24, 32, 48])
    expect(scale.height).toEqual({ pager: 30, callout: 42, tab: 44, option: 52 })
    expect(scale.motion).toEqual({ focus: 100, page: 300, slab: 500 })
  })

  it('keeps every spacing step on Tailwind\'s own 4px grid, so p-1 … p-12 are the ladder', () => {
    expect(scale.space.map(px => px / 4)).toEqual([1, 2, 3, 4, 6, 8, 12])
  })

  it('has scale.css generated from scale.json (run `node scripts/gen-theme.mjs`)', () => {
    expect(readFileSync(paths(repo).css, 'utf8')).toBe(scaleCss(readScale(repo)))
  })

  it('has the Swift constants generated from scale.json too (TASTE-103; run `node scripts/gen-theme.mjs`)', () => {
    expect(readFileSync(paths(repo).swift, 'utf8')).toBe(scaleSwift(readScale(repo)))
  })

  it('names the native colour roles exactly as derive() does', () => {
    expect(colorVariables.map(camelName)).toEqual([...colorKeys])
  })

  it('is loaded through the Tailwind entry', () => {
    expect(readFileSync(join(repo, 'ui/src/pad/theme.css'), 'utf8')).toContain('@import "../theme/scale.css";')
  })
})

describe('the theme on the root', () => {
  it('names the same colours in the CSS and in applyTheme()', () => {
    expect(colorKeys.map(cssName)).toEqual(colorVariables)
    expect(cssName('onSlab2')).toBe('on-slab-2')
  })

  it('sets every colour, the leans and the cuts, for every preset', () => {
    for (const preset of presets) {
      const vars = themeVariables(preset.theme), d = derive(preset.theme)
      expect(Object.keys(vars).length, preset.id).toBe(colorVariables.length + 6)
      for (const value of Object.values(vars)) expect(value, preset.id).not.toBe('')
      expect(vars['--slab']).toBe(d.slab)
      expect(+vars['--cut-tl']).toBeCloseTo(d.lean.cut[0], 4)
    }
  })

  it('changes only the root: its variables and two marks', () => {
    const child = document.createElement('div')
    document.body.appendChild(child)
    applyTheme(presetById('grid')!.theme)
    const root = document.documentElement
    expect(root.dataset).toMatchObject({ tex: 'glow', tone: 'dark' })
    expect(root.style.getPropertyValue('--slab')).toBe('#19e3ff')
    applyTheme(presetById('clearSky')!.theme)
    expect(root.dataset).toMatchObject({ tex: 'flat', tone: 'light' })
    expect(root.style.getPropertyValue('--on-slab')).toBe('#ffffff')
    expect(root.style.getPropertyValue('--cut-tr')).toBe('0.0000')
    expect(child.getAttribute('style')).toBeNull()
    child.remove()
  })
})
