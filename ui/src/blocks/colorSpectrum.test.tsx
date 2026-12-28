// ST-04 · 小色谱: one block with everything (plane, hue, value box, candidates), controlled, and driven by the controller
// once it is picked up (padhold): ← → saturation, ↑ ↓ brightness, PageUp / PageDown (L2 / R2) hue, + (△) next candidate,
// Enter (✕) done. 还原此色 goes back to the colour it opened on.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { t } from '../i18n'
import { ColorSpectrum, readHex } from './colorSpectrum'
import { toHsv } from './colorPicker'

const colors = [{ id: 'a', value: '#ff0000', name: '红' }, { id: 'b', value: '#00ff00', name: '绿' }]
function Harness({ seen, done }: { seen: string[]; done: () => void }) {
  return <ColorSpectrum label="面板" value={seen.at(-1) ?? '#336699'} start="#336699" colors={colors}
    onChange={color => seen.push(color)} onPick={color => seen.push(`pick ${color}`)} onDone={done} />
}

describe('小色谱 (ST-04)', () => {
  it('reads a typed value: #rgb, rgb, #rrggbb, rrggbb; anything else is no colour', () => {
    expect(readHex('#ABC')).toBe('#aabbcc')
    expect(readHex(' 12ab34 ')).toBe('#12ab34')
    expect(readHex('#12ab3')).toBeNull()
    expect(readHex('blue')).toBeNull()
  })

  it('has all its parts in one layer, no 「更多」 and no system picker', () => {
    const { container } = render(<Harness seen={[]} done={() => undefined} />)
    expect(container.querySelector('.b-spectrum-plane[data-pad-hold]')).toBeTruthy()
    expect(container.querySelector('.b-spectrum-hue')).toBeTruthy()
    expect(screen.getByRole('textbox', { name: t('color.spectrum.hex.label') })).toBeTruthy()
    expect(screen.getByRole('radiogroup', { name: t('color.spectrum.swatches.label') }).querySelectorAll('button')).toHaveLength(colors.length)
    expect(container.querySelector('.b-swatch-custom, .b-colorpad, input[type="color"]')).toBeNull()
  })

  it('takes the keys only while picked up, each a step of its own axis; Enter is done', () => {
    const seen: string[] = []
    let done = 0
    const view = render(<Harness seen={seen} done={() => { done++ }} />)
    const plane = view.container.querySelector<HTMLElement>('.b-spectrum-plane')!
    fireEvent.keyDown(plane, { key: 'ArrowLeft' })
    expect(seen).toEqual([])
    act(() => { plane.dispatchEvent(new CustomEvent('padhold', { detail: true, bubbles: true })) })
    const before = toHsv('#336699')
    act(() => { fireEvent.keyDown(plane, { key: 'ArrowLeft' }) })
    expect(Math.abs(toHsv(seen.at(-1)!).s - (before.s - 5))).toBeLessThan(1.5)
    view.rerender(<Harness seen={seen} done={() => { done++ }} />)
    act(() => { fireEvent.keyDown(plane, { key: 'ArrowUp' }) })
    expect(Math.abs(toHsv(seen.at(-1)!).v - (before.v + 5))).toBeLessThan(1.5)
    view.rerender(<Harness seen={seen} done={() => { done++ }} />)
    act(() => { fireEvent.keyDown(plane, { key: 'PageUp' }) })
    expect(Math.abs(toHsv(seen.at(-1)!).h - (before.h + 5))).toBeLessThan(1.5)
    view.rerender(<Harness seen={seen} done={() => { done++ }} />)
    act(() => { fireEvent.keyDown(plane, { key: '+' }) })
    expect(seen.at(-1)).toBe('#ff0000')
    act(() => { fireEvent.keyDown(plane, { key: 'Enter' }) })
    expect(done).toBe(1)
  })

  it('a candidate clicked is picked; 还原此色 goes back to where it opened', () => {
    const seen: string[] = ['#000000']
    const view = render(<Harness seen={seen} done={() => undefined} />)
    fireEvent.click(screen.getByRole('radio', { name: '绿' }))
    expect(seen.at(-1)).toBe('pick #00ff00')
    seen.push('#000000'); view.rerender(<Harness seen={seen} done={() => undefined} />)
    fireEvent.click(screen.getByRole('button', { name: t('color.spectrum.restore.action') }))
    expect(seen.at(-1)).toBe('#336699')
  })
})
