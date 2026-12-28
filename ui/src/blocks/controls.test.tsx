// R3-06 (design.md §3.13 C): the switch, the slider, the charts and the text selection take the theme's colours; no
// system blue is left.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { read, uiSource } from '../rules/scan'
import { makePens } from '../theme/pens'
import { presets } from '../theme'
import { Slider } from '.'

const css = (file: string) => read(file).replace(/\/\*[\s\S]*?\*\//g, '')

describe('控件的颜色 (R3-06)', () => {
  it('has no accent colour of its own: --accent is the slab, its words the text colour', () => {
    const root = css(join(uiSource, 'styles.css')).match(/:root \{([\s\S]*?)\n\}/)![1]
    expect(root).toMatch(/--accent: var\(--slab\);/)
    expect(root).toMatch(/--accent-text: currentColor;/)
    expect(root).not.toMatch(/--accent[\w-]*: oklch/)
  })

  it('switch: an ink ring and knob; on is 光 with 光上的字; in a row turned 光 the other way round', () => {
    const own = css(join(uiSource, 'blocks/controls.css'))
    expect(own).toMatch(/\.ui-switch \{[^}]*border: 1\.5px solid var\(--ink\);[^}]*background: transparent;/)
    expect(own).toMatch(/\.ui-switch\[data-state="checked"\] \{ background: var\(--acid\); \}/)
    expect(own).toMatch(/\.ui-switch\[data-state="checked"\] \.ui-switch-thumb \{[^}]*background: var\(--on-acid\);/)
    const focus = css(join(uiSource, 'blocks/refit.css'))
    expect(focus).toMatch(/\[data-pad-focus=""\] \.ui-switch\[data-state="checked"\] \.ui-switch-thumb \{ background: var\(--acid\); \}/)
  })

  it('slider: a rule-coloured rail, the filled part 板 (字 on the slab, the bar and a drawer), an ink slanted knob', () => {
    render(<Slider label="强度" value={25} min={0} max={100} onCommit={() => undefined} />)
    const rail = screen.getByRole('slider', { name: '强度' }).parentElement!
    expect(rail.style.getPropertyValue('--b-fill')).toBe('25%')
    const own = css(join(uiSource, 'blocks/controls.css'))
    expect(own).toMatch(/\.b-slider-rail \{ --b-slider-fill: var\(--slab\);/)
    expect(own).toMatch(/\[data-surface="slab"\] \.b-slider-rail[^{]*\{ --b-slider-fill: var\(--ink\); \}/)
    expect(own).toMatch(/::-webkit-slider-thumb \{[^}]*background: var\(--ink\);[^}]*clip-path: polygon/)
  })

  it('selection is 光 with 光上的字', () => {
    expect(css(join(uiSource, 'blocks/controls.css'))).toMatch(/::selection \{ background: var\(--acid\); color: var\(--on-acid\); \}/)
  })

  it('charts: the line is 字, the area 板 (lifted until it shows), the picked point 光', () => {
    for (const preset of presets) for (const surface of ['paper', 'slab', 'bar'] as const) {
      const pen = makePens(preset.theme, surface)
      expect(pen.line, `${preset.id} ${surface}`).toBe(pen.text)
      expect(pen.area).not.toBe(pen.ground)
    }
  })
})
