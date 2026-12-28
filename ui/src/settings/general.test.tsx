// FIX-1208 · 2: 设置 › 通用 chooses the theme again — a rack of every theme, one tap wears it; 「新的一套」 at its end and
// 「改这套」 below it go to 工坊 › 主题 (a copy of the worn one, or the worn one itself).
import { act, fireEvent, render, within } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { WorkshopNavigation } from '../workshop/navigation'
import { section } from './sections/general'

describe('设置 › 通用 › 主题 (FIX-1208 · 2)', () => {
  it('one tap on a theme wears it; 新的一套 and 改这套 open 工坊 › 主题', async () => {
    const f = fixture(), openWorkshop = vi.fn()
    function Harness() { return section.render(useDSControl(f.client, async () => true)) }
    const view = render(<PadProvider client={f.client}><WorkshopNavigation.Provider value={openWorkshop}><Harness /></WorkshopNavigation.Provider></PadProvider>)
    await act(async () => f.initial())
    const rack = within(view.container.querySelector<HTMLElement>('[data-setting="theme"] .b-rack')!)
    expect(rack.getAllByRole('button').length).toBeGreaterThanOrEqual(8)
    // Focus alone wears nothing: walking down the column past the rack must not change the window.
    fireEvent.focus(rack.getByRole('button', { name: t('theme.preset.acidRain.label') }))
    expect(f.messages.some(message => message.type === 'useTheme')).toBe(false)
    await act(async () => { fireEvent.click(rack.getByRole('button', { name: t('theme.preset.nightFlight.label') })) })
    expect(f.messages.some(message => message.type === 'useTheme' && message.payload.id === 'nightFlight')).toBe(true)
    fireEvent.click(rack.getByRole('button', { name: t('theme.workshop.new.action') }))
    expect(openWorkshop).toHaveBeenLastCalledWith({ tool: 'theme', open: 'new' })
    fireEvent.click(view.container.querySelector<HTMLElement>('[data-setting="theme.edit"] button, [data-setting="theme.edit"][role=button]')!)
    expect(openWorkshop).toHaveBeenLastCalledWith({ tool: 'theme' })
    view.unmount(); f.client.dispose()
  })
})

describe('设置 › 通用 › 开机自启 (LOGIN-START)', () => {
  it('asks the system, shows what it answers, and is not there in a build that cannot', async () => {
    const f = fixture()
    f.snapshot.startAtLogin = { state: 'off' }
    function Harness() { return section.render(useDSControl(f.client, async () => true)) }
    const view = render(<PadProvider client={f.client}><Harness /></PadProvider>)
    await act(async () => f.initial())
    const row = () => view.container.querySelector<HTMLElement>('[data-setting="startup.login"]')
    const control = () => view.getByRole('switch', { name: t('startup.login.label') })
    const press = async (answer: unknown) => {
      await act(async () => { fireEvent.click(control()) })
      const at = f.messages.map(message => message.type).lastIndexOf('setStartAtLogin')
      expect(f.messages[at].payload).toEqual({ enabled: true })
      await act(async () => f.reply(at, { startAtLogin: answer }))
    }
    // Off in the system's own list: it opens there, and the switch stays off.
    await press({ state: 'blocked' }); expect(control().getAttribute('aria-checked')).toBe('false')
    await press({ state: 'on' }); expect(control().getAttribute('aria-checked')).toBe('true')
    await act(async () => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, startAtLogin: null } }))
    expect(row()).toBeNull()
    view.unmount(); f.client.dispose()
  })
})
