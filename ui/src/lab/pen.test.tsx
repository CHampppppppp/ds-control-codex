// FIX-1207 ④: the pen's colours are the theme's own — 光 first (the default), one swatch per colour, no free picker.
import { describe, expect, it } from 'vitest'
import { render } from '@testing-library/react'
import { SwatchField } from '../blocks'
import { presets } from '../theme/presets'
import { penSwatches } from './experiments/airDraw'

const colorsOf = (id: string) => presets.find(preset => preset.id === id)!.theme.colors

describe('the pen colours', () => {
  it('start with the theme\'s 光 and name the roles, never a colour code', () => {
    const swatches = penSwatches(colorsOf('acidRain'))
    expect(swatches.map(swatch => swatch.id)).toEqual(['acid', 'slab', 'alert', 'ink', 'paper'])
    expect(swatches[0].value).toBe(colorsOf('acidRain').acid)
    for (const swatch of swatches) expect(swatch.name).not.toMatch(/#/)
  })
  it('show one swatch for a colour two roles share (光 the same as 板)', () => {
    const same = { ...colorsOf('grid'), acid: colorsOf('grid').slab }
    expect(penSwatches(same).map(swatch => swatch.id)).toEqual(['acid', 'alert', 'ink', 'paper'])
  })
  it('offer no free picker when told not to', () => {
    const { container } = render(<SwatchField named picker={false} label="笔" colors={penSwatches(colorsOf('grid'))} value={colorsOf('grid').acid} onCommit={() => undefined} />)
    expect(container.querySelector('.b-swatch-custom, input[type="color"]')).toBeNull()
    expect(container.querySelectorAll('[role="radio"]')).toHaveLength(5)
  })
})
