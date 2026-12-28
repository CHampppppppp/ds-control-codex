import { act, fireEvent, render } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { stageFixture } from '../test/padRig'
import { t } from '../i18n'
import { section } from '../settings/sections/controller'
import { BridgeProvider } from '../workshop/bridge'
import { pollMilliseconds, type VoiceDriverStatus } from './VoiceDriver'

afterEach(() => vi.useRealTimers())

describe('设置 › 手柄 › 语音键盘驱动 (XP-310)', () => {
  const open = async (state: VoiceDriverStatus['state']) => {
    const f = stageFixture()
    let now: VoiceDriverStatus = { state, result: null, holdKey: 'rightalt', toggleKey: 'rightalt+space' }
    f.answers.voiceDriver = () => now
    function Harness() { return section.render(useDSControl(f.client, async () => true)) }
    const view = render(<PadProvider client={f.client}><BridgeProvider client={f.client}><Harness /></BridgeProvider></PadProvider>)
    await act(async () => { await new Promise(resolve => setTimeout(resolve, 0)) })
    const row = () => view.container.querySelector<HTMLElement>('[data-setting="voiceDriver"]')
    return { f, view, row, set: (next: Partial<VoiceDriverStatus>) => { now = { ...now, ...next } } }
  }
  const asked = (f: ReturnType<typeof stageFixture>, action: string) => f.messages.filter(message => message.type === 'voiceDriver' && message.payload.action === action).length

  it('is not there where it is not needed or already works', async () => {
    for (const state of ['notNeeded', 'ready'] as const) { const { row, view, f } = await open(state); expect(row()).toBeNull(); view.unmount(); f.client.dispose() }
  })
  it('installs only when pressed, says when the administrator said no, and restarts only when pressed', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true })
    const { f, view, row, set } = await open('missing')
    await act(async () => { fireEvent.click(row()!.querySelector('button') ?? row()!) })
    expect(asked(f, 'install')).toBe(0)
    set({ state: 'installing' })
    await act(async () => { fireEvent.click(view.getByRole('button', { name: t('voiceDriver.install.action') })) })
    expect(asked(f, 'install')).toBe(1)
    set({ state: 'missing', result: 'declined' })
    await act(async () => { await vi.advanceTimersByTimeAsync(pollMilliseconds + 50) })
    expect(view.getByText(t('voiceDriver.result.declined.error'))).toBeTruthy()
    set({ state: 'restart', result: null })
    await act(async () => { fireEvent.click(view.getByRole('button', { name: t('voiceDriver.install.action') })) })
    expect(asked(f, 'restart')).toBe(0)
    await act(async () => { fireEvent.click(view.getByRole('button', { name: t('voiceDriver.restart.action') })) })
    expect(asked(f, 'restart')).toBe(1)
    view.unmount(); f.client.dispose()
  })
})
