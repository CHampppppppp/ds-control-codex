// ST-14 · F8: every settings group the registry has is reachable in the window, and so are the ways in from other pages:
// 技能轮 → 光标与按键 (系统手势), 提醒 › 通用 (the 「提醒与休眠」 group the 提醒 page borrows), 提醒 → 工坊 › 语音,
// 通用 → 工坊 › 主题. The stick trial is one row of 光标与按键.
import { act, fireEvent, screen, render, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { fixture, openTab } from '../test/setup'
import { blankReminder, type ReminderStatus } from '../contracts/reminders'
import { forgetSections } from '../blocks'
import { t } from '../i18n'
import { openSettingsEvent, settingsSections, settingsTabs } from './registry'

vi.mock('../components/DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))
const { App } = await import('../App')

afterEach(() => forgetSections())
const settle = async (ms = 50) => { await act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) }) }
const pageTab = () => document.querySelector('[role="tablist"][aria-label="配置分页"] [aria-selected="true"]')?.textContent
const sectionTab = () => document.querySelector('[data-pad-sections] [role="tab"][aria-selected="true"]')?.textContent
const shownPanel = () => [...document.querySelectorAll<HTMLElement>('[role="tabpanel"]')].find(panel => !panel.hidden && !panel.closest('[hidden]'))

async function start() {
  const f = fixture()
  const item = { ...blankReminder([]), id: 'water', name: '喝水', label: '喝水', rule: { at: ['10:00'] }, next: null, upcoming: [] }
  f.snapshot.reminders = { workday: { start: 540, end: 1020 }, voice: 'kokoro', playing: null, edited: false, builtinVoices: ['water'], cues: [], items: [item] } as ReminderStatus as never
  f.snapshot.handoff = { enabled: false, edge: 'right', peer: null, target: 'local', computers: [{ key: '', name: 'Air', named: false, symbol: 'house', slot: 'up', own: true, online: true, here: true }] }
  render(<App client={f.client} />)
  await act(async () => f.initial())
  await settle()
  return f
}

describe('设置 · every group and every way in (ST-14, F8)', () => {
  it('has a section for every group, and the window shows each settings group with its rows', async () => {
    for (const tab of settingsTabs) expect(settingsSections.some(section => section.tab === tab), tab).toBe(true)
    await start()
    openTab('设置'); await settle()
    const groups = settingsTabs.filter(tab => tab !== 'reminders')
    for (const tab of groups) {
      const name = t.of('settings.tab', `${tab}.name`)
      fireEvent.click(within(document.querySelector<HTMLElement>('[data-pad-sections]')!).getByRole('tab', { name })); await settle()
      expect(sectionTab(), tab).toBe(name)
      expect(shownPanel()?.querySelector('[data-setting], [data-group], [data-section]'), tab).toBeTruthy()
    }
    // 光标与按键 has the stick trial.
    fireEvent.click(within(document.querySelector<HTMLElement>('[data-pad-sections]')!).getByRole('tab', { name: t('settings.tab.input.name') })); await settle()
    expect(screen.getByRole('button', { name: new RegExp(t('settings.trial.title')) })).toBeTruthy()
  })

  it('opens 光标与按键 from another page (技能轮 → 系统手势), and the 提醒 page for its own group', async () => {
    await start()
    openTab('键位'); await settle()
    await act(async () => { window.dispatchEvent(new CustomEvent(openSettingsEvent, { detail: 'input' })) }); await settle()
    expect(pageTab()).toBe('设置')
    expect(sectionTab()).toBe(t('settings.tab.input.name'))
    await act(async () => { window.dispatchEvent(new CustomEvent(openSettingsEvent, { detail: 'reminders' })) }); await settle()
    expect(pageTab()).toBe('提醒')
  })

  it('reaches 提醒 › 通用 (the borrowed group), 提醒 → 工坊 › 语音 and 通用 → 工坊 › 主题', async () => {
    await start()
    openTab('提醒'); await settle()
    fireEvent.click(screen.getByRole('button', { name: new RegExp(`^${t('reminders.general.title')}`) })); await settle()
    expect(document.querySelector('[data-group="alarms"], [data-setting^="reminders."], [data-setting^="parameters."]')).toBeTruthy()
    // The rule's 「在工坊里新建」 (语音) goes to 工坊 › 语音.
    fireEvent.click(screen.getByRole('button', { name: new RegExp(`^${t('reminders.general.title')}`) })); await settle()
    fireEvent.click(screen.getAllByRole('button', { name: /喝水/ })[0]); await settle()
    fireEvent.click(screen.getByRole('button', { name: t('reminders.voice.new.label', { name: '喝水' }) })); await settle(400)
    expect(pageTab()).toBe('工坊')
    expect(sectionTab()).toBe(t('workshop.tool.voice.name'))
    // 通用 › 改这套 goes to 工坊 › 主题.
    openTab('设置'); await settle()
    fireEvent.click(within(document.querySelector<HTMLElement>('[data-pad-sections]')!).getByRole('tab', { name: t('settings.tab.general.name') })); await settle()
    fireEvent.click(document.querySelector<HTMLElement>('[data-setting="theme.edit"]')!); await settle(400)
    expect(pageTab()).toBe('工坊')
    expect(sectionTab()).toBe(t('workshop.tool.theme.name'))
  })
})
