// CROSS-LIT (维护人 12-09, build ebe92f82): on the home page (键位 › 手柄) the controller model showed ✕ lit with nothing
// pressed. The cause: the page model started with ✕ (`buttonA`) chosen and handed that choice to the 3D scene as its
// selection, which only a click on empty canvas ever cleared. Rule: the model lights a key only while it is held, while
// its label is pointed at, or while its drawer is open. Nothing lights at rest.
import { act, fireEvent, render } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import type { ControllerInputId } from '../contracts'
import { fixture } from '../test/setup'

// What the page asks the 3D scene to light, render by render (the scene itself needs WebGL).
const lit = vi.hoisted(() => ({ last: null as null | { selectedInput: ControllerInputId | null; pointedInput?: ControllerInputId | null; guideInputs?: ReadonlySet<ControllerInputId>; activeValuesRef: { current: Partial<Record<ControllerInputId, number>> } } }))
vi.mock('./DualSenseScene', () => ({
  DualSenseScene: (props: NonNullable<typeof lit.last>) => { lit.last = props; return <div data-testid="scene" /> }
}))
const { App } = await import('../App')

/** The keys the scene would light from the page's say: its selection, the pointed label, a guide. */
const shown = () => {
  const scene = lit.last!
  return [scene.selectedInput, scene.pointedInput ?? null, ...(scene.guideInputs ?? [])].filter(Boolean)
}

describe('CROSS-LIT: the home model lights nothing at rest', () => {
  it('starts with no key chosen, lights the key whose drawer is open, and goes dark when it closes', async () => {
    const f = fixture()
    const view = render(<App client={f.client} />)
    await act(async () => f.initial())
    expect(lit.last, 'the home page shows the controller').not.toBeNull()
    expect(shown(), 'nothing is pressed, pointed at or open: nothing lights').toEqual([])

    // A press lights its key through the live values only, and its release clears it.
    const live = { sampledAt: 1, sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 } }
    act(() => f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, buttons: ['cross'], sequence: 1 } }))
    expect(lit.last!.activeValuesRef.current.buttonA).toBe(1)
    act(() => f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, buttons: [], sequence: 2 } }))
    expect(lit.last!.activeValuesRef.current.buttonA ?? 0).toBe(0)
    expect(shown()).toEqual([])

    // Opening ✕'s label lights ✕ while its drawer is open; closing it puts the model back at rest.
    const label = view.container.querySelector<HTMLButtonElement>('.b-keylabel[data-key="base.cross"]')!
    expect(label, 'the ✕ label is on the overview').not.toBeNull()
    fireEvent.click(label)
    expect(lit.last!.selectedInput).toBe('buttonA')
    vi.useFakeTimers()
    fireEvent.click(view.container.ownerDocument.querySelector('dialog.b-drawer')!)
    await act(async () => { vi.runAllTimers() })
    vi.useRealTimers()
    expect(view.container.ownerDocument.querySelector('dialog.b-drawer'), 'the drawer is closed').toBeNull()
    label.blur(); fireEvent.pointerLeave(label)
    expect(shown(), 'the drawer closed: nothing lights').toEqual([])
    view.unmount(); f.client.dispose()
  })
})
