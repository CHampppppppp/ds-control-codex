// TASTE-605: the light bar follows the theme (`light.followTheme`). With it off the page reads, shows and sends exactly
// what it did before. PF-02: a 方案 no longer puts on a theme of its own.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { useDSControl, type DSControlModel } from '../hooks/useDSControl'
import { fixture } from '../test/setup'
import { presetById } from '.'
import { shownColor, themeLight } from '../lights/model'
import { LightBench } from '../lights/LightBench'
import type { Config } from '../contracts'
import type { LightLook } from '../contracts/lights'

const chrome = 'com.google.Chrome'
const look = (color: string): LightLook => ({ color, effect: 'breathe', period: 4, min: 0.2, max: 1, curve: 1.4, duty: 0.5, player: '00100' })
const defaults = [
  { name: 'off', label: '关', timed: false, look: look('#ff7300') },
  { name: 'listening', label: '听写', timed: false, look: { ...look('inherit'), player: 'inherit' } },
  { name: 'normal', label: '正常', timed: false, look: look('#004dff') },
]
/** Only what `lights/model.ts` reads of the model. */
const modelWith = (light: Record<string, unknown>, acid?: string) => ({
  envelope: { config: { light }, catalog: { settings: [{ path: 'light.states', defaults }] } },
  snapshot: acid ? { theme: { id: 'x', theme: { ...presetById('grid')!.theme, colors: { ...presetById('grid')!.theme.colors, acid } } } } : undefined,
}) as unknown as DSControlModel

describe('the light bar follows the theme', () => {
  it('off: every colour is the look\'s own, as before', () => {
    const model = modelWith({}, '#123456')
    expect(themeLight(model)).toBeNull()
    expect(shownColor(model, 'normal', look('#004dff'))).toBe('#004dff')
    expect(shownColor(model, 'listening', look('inherit'))).toBe('#004dff')
    expect(themeLight(modelWith({ followTheme: false }, '#123456'))).toBeNull()
  })

  it('on: 「正常」 and the states that take its colour wear the worn theme\'s 光; the others keep theirs', () => {
    const model = modelWith({ followTheme: true }, '#d4ff2a')
    expect(themeLight(model)).toBe('#d4ff2a')
    expect(shownColor(model, 'normal', look('#004dff'))).toBe('#d4ff2a')
    expect(shownColor(model, 'listening', look('inherit'))).toBe('#d4ff2a')
    expect(shownColor(model, 'off', look('#ff7300'))).toBe('#ff7300')
    // Another theme worn: the next reading follows it.
    expect(themeLight(modelWith({ followTheme: true }, '#4a2bff'))).toBe('#4a2bff')
  })

  it('灯光: a 「跟着主题」 switch first, written at once; on, the colour is greyed and says it follows the theme', async () => {
    const f = fixture()
    f.envelope.catalog.settings = [{ path: 'light.states', defaults } as never]
    let model: DSControlModel | null = null
    const emit = vi.fn()
    function Page() { model = useDSControl(f.client); return <LightBench model={model} client={f.client} intent={null} emit={emit} done={async () => {}} changed={() => {}} /> }
    render(<Page />)
    await act(async () => f.initial())
    const toggle = screen.getAllByRole('switch', { name: '跟着主题' })[0]
    expect(toggle.getAttribute('aria-checked')).toBe('false')
    expect(screen.queryByText('正在跟着主题')).toBeNull()
    for (const field of screen.getAllByLabelText('颜色')) expect(field.closest('[disabled], [aria-disabled="true"], [data-disabled]')).toBeNull()
    await act(async () => { fireEvent.click(toggle) })
    const sent = f.messages.filter(m => m.type === 'applyConfig').at(-1)
    expect((sent?.payload.config as Config & { light?: { followTheme?: boolean } }).light?.followTheme).toBe(true)
    expect(emit).toHaveBeenCalledWith('play')
    await act(async () => f.reply(f.messages.indexOf(sent!), { ...structuredClone(f.envelope), config: sent!.payload.config, revision: { sessionID: 'session', counter: 2 } }))
    expect(screen.getByText('正在跟着主题')).toBeTruthy()
    expect(model).not.toBeNull()
    f.client.dispose()
  })
})
