// ST-14 · 设置 › 光标与按键 › 试推光标摇杆: the trial shows what the App does with the real push, claims the sticks only
// while it is open (no stick steps: the push never walks the page), and gives them back on leaving, on a stick come
// home, and when the controller goes.
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { BridgeProvider } from '../workshop/bridge'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { section } from './sections/input'
import { resetTrial, pushAt } from './StickTrial'
import { shaped } from './stickShape'

afterEach(resetTrial)

function setup() {
  const f = fixture()
  f.envelope.config.parameters = { ...f.envelope.config.parameters, cursorDeadzone: 0.1, cursorOuterDeadzone: 0.15, cursorAxisDeadzone: 0.2, cursorCurve: 2 }
  f.envelope.defaults = structuredClone(f.envelope.config)
  f.envelope.catalog.parameters.push(
    { path: 'cursorDeadzone', label: '光标死区', kind: 'number', min: 0, max: 0.9 },
    { path: 'cursorOuterDeadzone', label: '光标外圈', kind: 'number', min: 0, max: 0.5 },
    { path: 'cursorAxisDeadzone', label: '光标轴向死区', kind: 'number', min: 0, max: 0.5 },
    { path: 'cursorCurve', label: '光标曲线', kind: 'number', min: 1, max: 3 },
  )
  function Harness() { return <>{section.render(useDSControl(f.client, async () => true))}</> }
  const view = render(<BridgeProvider client={f.client}><PadProvider client={f.client}><Harness /></PadProvider></BridgeProvider>)
  let sequence = 0
  const push = (x: number, y: number, right = { x: 0, y: 0 }) => act(() => f.client.receive({ version: 1, type: 'liveInput',
    payload: { sequence: ++sequence, sampledAt: sequence, buttons: [], sticks: { left: { x, y }, right }, triggers: { l2: 0, r2: 0 } } }))
  const captures = () => f.messages.filter(message => message.type === 'labCapture').map(message => message.payload.on)
  const cues = () => f.messages.filter(message => message.type === 'padCue').map(message => message.payload.cue)
  const figure = () => view.container.querySelector<HTMLElement>('[data-stick-trial]')
  const open = async () => {
    await act(async () => { fireEvent.click(screen.getByRole('button', { name: new RegExp(t('settings.trial.title')) })) })
    // The panel follows the focus to a trial row.
    const row = view.container.querySelector<HTMLElement>('.b-layer-content [data-setting="parameters.cursorDeadzone"]')!
    await act(async () => { fireEvent.focusIn(row) })
  }
  const leave = async () => { await act(async () => { fireEvent.click(view.container.querySelector('.b-layer-back')!) }) }
  return { f, view, push, captures, cues, figure, open, leave }
}

describe('设置 › 光标与按键 › 试推光标摇杆 (ST-14)', () => {
  it('claims the sticks only while open and reads what Desktop.shaped gives for the real push', async () => {
    const { f, view, push, captures, cues, figure, open, leave } = setup()
    await act(async () => f.initial())
    expect(captures()).toEqual([])
    await open()
    expect(captures()).toEqual([true])
    expect(f.messages.find(message => message.type === 'labCapture')!.payload).toEqual({ on: true, effect: 'off' })
    expect(figure()!.dataset.stickTrial).toBe('pad')
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.left.status'))
    const reads = (x: number, y: number) => {
      push(x, y)
      const out = shaped(x, y, { dead: 0.1, outer: 0.15, axis: 0.2, exponent: 2 })
      return figure()!.getAttribute('aria-label')!.includes(t('settings.trial.reading.status', { push: Math.round(Math.min(1, Math.hypot(x, y)) * 100), speed: Math.round(Math.min(1, Math.hypot(out.x, out.y)) * 1600) }))
    }
    // Centre, inside and on the dead zone, past it, the axis drop, the outer ring, the extreme.
    for (const [x, y] of [[0, 0], [0.05, 0.05], [0.1, 0], [0.3, 0.4], [0.9, 0.1], [0.85, 0], [1, 1], [-0.6, -0.5]]) expect(reads(x, y), `${x},${y}`).toBe(true)
    expect(reads(0.1, 0) && figure()!.getAttribute('aria-label')!.endsWith(t('settings.trial.reading.status', { push: 10, speed: 0 }))).toBe(true)
    // Leaving the dead zone ticks, the full push hits the edge.
    expect(cues()).toContain('detent'); expect(cues()).toContain('edge')
    // Left while pushed: the claim stays until the stick comes home, so the push never becomes a step.
    push(0.9, 0)
    await leave()
    expect(view.container.querySelector('.b-layer-content')).toBeNull()
    expect(document.activeElement?.closest('[data-setting]')?.getAttribute('data-setting')).toBe('input.stickTrial')
    expect(captures()).toEqual([true])
    push(0.1, 0)
    expect(captures()).toEqual([true, false])
  })

  it('follows the right stick when the sticks are swapped, and gives the sticks back when the controller goes', async () => {
    const { f, push, captures, figure, open } = setup()
    f.envelope.config.parameters.swapSticks = true
    await act(async () => f.initial())
    await open()
    push(1, 0, { x: 0, y: 0 })
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.reading.status', { push: 0, speed: 0 }))
    push(0, 0, { x: 0, y: 1 })
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.right.status'))
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.reading.status', { push: 100, speed: 1600 }))
    await act(async () => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, connection: { state: 'notDetected', transport: null, deviceName: null, hidCount: 0 } } }))
    expect(captures()).toEqual([true, false])
    expect(figure()!.dataset.stickTrial).toBe('mouse')
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.simulated.status'))
  })

  it('without a controller it says 模拟 and the mouse pushes the drawing, back to the centre on letting go', async () => {
    const { f, captures, figure, open, view } = setup()
    f.snapshot.connection = { state: 'notDetected', transport: null, deviceName: null, hidCount: 0 }
    await act(async () => f.initial())
    await open()
    expect(captures()).toEqual([])
    const svg = figure()!.querySelector('svg')!
    svg.getBoundingClientRect = () => ({ left: 0, top: 0, width: 168, height: 168, right: 168, bottom: 168, x: 0, y: 0, toJSON: () => ({}) })
    svg.setPointerCapture = () => undefined
    fireEvent.pointerDown(svg, { button: 0, clientX: 84 + 62 * 168 / 144, clientY: 84, pointerId: 1 })
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.reading.status', { push: 100, speed: 1600 }))
    fireEvent.pointerUp(svg, { pointerId: 1 })
    expect(figure()!.getAttribute('aria-label')).toContain(t('settings.trial.reading.status', { push: 0, speed: 0 }))
    expect(pushAt({ left: 0, top: 0, width: 168, height: 168 }, 84, 84 - 200)).toEqual({ x: 0, y: 1 })
    // The rows beside it are the page's own: the same parameter rows as in 「更多」.
    expect(within(view.container.querySelector<HTMLElement>('.b-layer-content')!).getAllByRole('group')[0]).toBeTruthy()
  })
})
