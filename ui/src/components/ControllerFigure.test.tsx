import { act, render } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { ControllerInputId } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { boardColumns } from '../core/callouts'
import type { PartBox } from './DualSenseScene'
import { ControllerFigure, type Callout } from './ControllerFigure'

// PROFILE-VIEW §17, PF-01: the picture is the GPU's; here it is a stand-in that keeps what the figure hands it.
const scene = vi.hoisted(() => ({ props: null as null | { attitudeRef?: unknown; onLayout?: (boxes: ReadonlyMap<ControllerInputId, PartBox>) => void } }))
vi.mock('./DualSenseScene', () => ({ DualSenseScene: (props: typeof scene.props) => { scene.props = props; return null } }))

const rect = (width: number, height: number) => ({ left: 0, top: 0, width, height, x: 0, y: 0, right: width, bottom: height, toJSON: () => ({}) }) as DOMRect
afterEach(() => vi.restoreAllMocks())

describe('PF-01: the profile board’s controller turns with the controller in the hand', () => {
  it('hands the picture the attitude while 跟随姿态 is on; the lines follow the parts, the callouts stay where they were laid out', () => {
    // A figure 1000 × 400: the picture between two 136 columns (it starts at 124), ○'s callout in the right column.
    vi.spyOn(Element.prototype, 'getBoundingClientRect').mockImplementation(() => rect(1000, 400))
    const attitudeRef = { current: { pitch: 0, roll: 0, yaw: 0 } }
    const model = (follow: boolean) => ({ activeValuesRef: { current: {} }, subscribeActiveValues: () => () => {}, attitudeRef, appearance: { shell: '#ffffff', follow } }) as unknown as DSControlModel
    const callouts: Callout[] = [{ id: 'base.circle', input: 'buttonB', side: 'right', content: '撤销' }]
    const figure = (follow: boolean) => <ControllerFigure model={model(follow)} label="Chrome" lit={new Set<ControllerInputId>(['buttonB'])} callouts={callouts} columns={boardColumns.wide} />
    const view = render(figure(true))
    expect(scene.props!.attitudeRef).toBe(attitudeRef)

    const line = () => view.container.querySelector('polyline')?.getAttribute('points')
    const top = () => (view.container.querySelector('[data-callout="buttonB"]') as HTMLElement | null)?.style.top
    act(() => scene.props!.onLayout!(new Map([['buttonB', [300, 100, 20, 20]]])))
    expect(line()).toBe('860,110 456,110 444,110')
    expect(top()).toBe('110px')
    // The controller tilts: ○ is drawn lower and further right; its line follows, its callout stays level with where ○ was.
    act(() => scene.props!.onLayout!(new Map([['buttonB', [310, 130, 20, 20]]])))
    expect(line()).toBe('860,110 466,110 454,140')
    expect(top()).toBe('110px')

    // 跟随姿态 off: the picture gets no attitude and eases back to the front.
    view.rerender(figure(false))
    expect(scene.props!.attitudeRef).toBeUndefined()
    view.unmount()
  })
})
