// B7 (issue #23): the lab shell says which triggers the experiment showing uses itself, so the engine does not turn
// small pages with them (pad/engine.ts, `data-pad-triggers-taken`). Air drawing holds R2; the others take none.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { LabView } from './LabView'
import { labExperiments, type LabExperiment } from './registry'

const fake = (id: string, order: number, triggers?: LabExperiment['triggers']): LabExperiment =>
  ({ id, label: id, order, triggers, render: () => <p>{id}</p> })

describe('the lab and the triggers (B7)', () => {
  it('names the triggers of the experiment showing, and none for one that takes none', () => {
    const view = render(<LabView experiments={[fake('draw', 1, ['r2']), fake('trial', 2)]} />)
    const lab = () => view.container.querySelector('[aria-label="实验室"]')!
    expect(lab().getAttribute('data-pad-triggers-taken')).toBe('r2')
    act(() => { fireEvent.click(screen.getByRole('tab', { name: 'trial' })) })
    expect(lab().hasAttribute('data-pad-triggers-taken')).toBe(false)
    view.unmount()
  })

  it('air drawing takes R2; the dice and the confirmation take none of their own', () => {
    expect(Object.fromEntries(labExperiments.map(item => [item.id, item.triggers ?? []])))
      .toEqual({ 'air-draw': ['r2'], dice: [], 'physical-confirm': [] })
  })
})
