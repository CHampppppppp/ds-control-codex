// TASTE-212: the pens read on their ground in every preset, follow a theme switch, and the plot files hold no colour.
import { read, repo } from '../rules/scan'
import { resolve } from 'node:path'
import { act, render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { contrast, reads } from './color'
import { defaultPreset, presets } from './presets'
import { setCurrentTheme } from './current'
import { GRAPHIC, makePens, pens, usePens, type Surface } from './pens'

const surfaces: Surface[] = ['paper', 'slab', 'bar']

describe('pens', () => {
  for (const preset of presets) for (const surface of surfaces) {
    it(`${preset.id} on ${surface}: curves and text read on the ground`, () => {
      const pen = makePens(preset.theme, surface)
      expect(contrast(pen.line, pen.ground)).toBeGreaterThanOrEqual(GRAPHIC)
      expect(contrast(pen.second, pen.ground)).toBeGreaterThanOrEqual(GRAPHIC)
      expect(reads(pen.text, pen.ground), `${pen.text} on ${pen.ground}`).toBe(true)   // 4.5, or light on a saturated ground (红线's slab)
      expect(contrast(pen.alert, pen.ground)).toBeGreaterThanOrEqual(GRAPHIC)
      expect(contrast(pen.hot, pen.ground)).toBeGreaterThanOrEqual(1.6)
    })
  }

  it('the per-frame pens follow the current theme', () => {
    const before = pens()
    expect(pens()).toBe(before)
    setCurrentTheme(presets.find(p => p.id === 'grid')!.theme)
    expect(pens().ground).not.toBe(before.ground)
    setCurrentTheme(defaultPreset.theme)
    expect(pens().ground).toBe(before.ground)
  })

  it('usePens re-renders a plot on a theme switch', () => {
    const seen: string[] = []
    const Plot = () => { const pen = usePens(); seen.push(pen.line); return null }
    render(<Plot />)
    act(() => setCurrentTheme(presets.find(p => p.id === 'acidRain')!.theme))
    act(() => setCurrentTheme(defaultPreset.theme))
    expect(new Set(seen).size).toBe(2)
    expect(seen[0]).toBe(seen[seen.length - 1])
  })
})

// The self-drawn editors take every colour from the pens. The light's own colour is content and lives in lights/palette.ts.
const plots = [
  'haptics/Envelope.tsx', 'triggers/TriggerGraph.tsx', 'triggers/CalibrationWizard.tsx',
  'workshop/parts/Waveform.tsx', 'lights/LightBench.tsx',
]
const literal = /#[0-9a-f]{3,8}\b|\b(?:rgba?|hsla?|oklch|oklab|color-mix)\(/i

describe('plot files', () => {
  for (const file of plots) it(`${file} has no colour literal`, () => {
    const source = read(resolve(repo, 'ui/src', file))
    const hits = source.split('\n').map((line, i) => [i + 1, line] as const).filter(([, line]) => literal.test(line))
    expect(hits).toEqual([])
  })
})
