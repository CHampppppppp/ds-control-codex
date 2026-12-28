// UI-0.6.1 · 提醒页, on a fixed clock: one row for each reminder however often it rings, its switch on the row, the next one
// due on the slab until a row is opened, 完成 back to the list; the timer, test and order controls; what is only looked at
// writes nothing; there is no 推迟 (no one-off schedule in the App).
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { blankReminder, type ReminderEntry, type ReminderStatus } from '../contracts/reminders'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { AmountRow } from '../blocks'
import { RemindersPanel, forgetReturn, returnToReminder } from './RemindersPanel'
import { BridgeProvider } from '../workshop/bridge'

afterEach(() => { vi.useRealTimers(); forgetReturn() })

/** A wall-clock time on the test machine (the page shows the Mac's own clock). Mon 2026-11-23 at 22:00 is now. */
const local = (day: number, h: number, m = 0) => new Date(2026, 10, day, h, m).toISOString()
const now = local(23, 22)
const entry = (id: string, name: string, more: Partial<ReminderEntry>, upcoming: string[] = []): ReminderEntry =>
  ({ ...blankReminder([]), id, name, label: name, days: [1, 2, 3, 4, 5, 6, 7], window: { start: '00:00', end: '24:00' }, next: upcoming[0] ?? null,
     upcoming: upcoming.map(at => ({ at, allowed: true })), ...more })
const reminders = (): ReminderStatus => ({ workday: { start: 540, end: 1020 }, voice: 'kokoro', playing: null, edited: true,
  horizon: { from: now, to: local(24, 22) }, builtinVoices: ['water'], cues: ['reminder-custom'],
  items: [
    entry('sleep', '睡觉', { rule: { at: ['23:30'] } }, [local(23, 23, 30)]),
    entry('water', '喝水', { rule: { every: 30 }, days: [1, 2, 3, 4, 5], window: { start: '07:00', end: '23:30' } }, [local(23, 22, 30), local(23, 23), local(24, 7), local(24, 7, 30), local(24, 8)]),
    entry('juice', '电量低', { rule: { battery: 20, rearm: 30 } }),
    entry('focus', '专注', { rule: { after: 25 }, timer: { running: false, remaining: 1500 } }),
    entry('off', '周末', { enabled: false, rule: { at: ['10:00'] } }),
  ] })

async function open(strict = false) {
  vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(new Date(now))
  const f = fixture()
  f.snapshot.reminders = reminders() as never
  function Harness() { return <RemindersPanel model={useDSControl(f.client, async () => true)} general={<p>shared</p>} /> }
  const view = render(<BridgeProvider client={f.client}><PadProvider client={f.client}><Harness /></PadProvider></BridgeProvider>, { reactStrictMode: strict })
  await act(async () => f.initial())
  return { f, view }
}
const listOf = (view: ReturnType<typeof render>) => view.container.querySelector<HTMLElement>('[data-pad-list]')!
const detailOf = (view: ReturnType<typeof render>) => view.container.querySelector<HTMLElement>('[data-pad-detail]')!
const row = (view: ReturnType<typeof render>, name: string) => within(listOf(view)).getByRole('button', { name })
/** What changes the configuration (the list's order included): validated, then applied. */
const writes = (f: ReturnType<typeof fixture>) => f.messages.filter(message => /Config$/.test(message.type) && message.type !== 'getConfig').map(message => message.type)

describe('提醒 · the list', () => {
  it('shows each reminder once, in its stored order, with when it rings and its switch', async () => {
    const { f, view } = await open()
    expect(within(listOf(view)).getAllByRole('button').map(button => button.getAttribute('aria-label')))
      .toEqual(['睡觉', '喝水', '电量低', '专注', '周末', t('reminders.general.title')])
    expect(row(view, '睡觉').textContent).toContain('每天 · 23:30')
    expect(row(view, '喝水').textContent).toContain('工作日 · 每 30 分钟 · 07:00–23:30')
    expect(row(view, '电量低').textContent).toContain(t('reminders.glance.battery.status', { level: 20 }))
    expect(within(listOf(view)).getAllByRole('switch').map(element => element.getAttribute('aria-checked'))).toEqual(['true', 'true', 'true', 'true', 'false'])
    expect(writes(f)).toEqual([])
    view.unmount(); f.client.dispose()
  })

  it('opens on the next one due; a row opens its settings, 完成 goes back to that row; nothing is written', async () => {
    const { f, view } = await open()
    expect(view.container.querySelector('[data-reminder], [aria-current]')).toBeNull()
    expect(detailOf(view).querySelector('output')!.textContent).toBe('22:30')
    expect(detailOf(view).textContent).toContain('下一次 · 今天 · 30 分钟后')
    fireEvent.click(row(view, '睡觉'))
    expect(view.container.querySelector<HTMLElement>('[data-reminder]')!.dataset.reminder).toBe('sleep')
    expect(row(view, '睡觉').getAttribute('aria-current')).toBeTruthy()
    expect(detailOf(view).contains(document.activeElement)).toBe(true)
    // Not offered: the App has no one-off schedule (STAGE §4.4); the switch turns the whole reminder off.
    expect(screen.queryByRole('button', { name: /推迟/ })).toBeNull()
    fireEvent.click(within(detailOf(view)).getByRole('button', { name: t('action.done.action') }))
    expect(view.container.querySelector('[data-reminder]')).toBeNull()
    expect(document.activeElement).toBe(row(view, '睡觉'))
    expect(writes(f)).toEqual([])
    view.unmount(); f.client.dispose()
  })

  it('a switch on a row turns that reminder over without opening it', async () => {
    const { f, view } = await open()
    await act(async () => { fireEvent.click(within(listOf(view)).getByRole('switch', { name: t('reminders.switch.label', { name: '周末' }) })) })
    expect(view.container.querySelector('[data-reminder]')).toBeNull()
    const sent = f.messages.find(message => message.type === 'validateConfig' || message.type === 'applyConfig')!
    const items = (sent.payload as { config: { reminders: { items: { id: string; enabled: boolean }[] } } }).config.reminders.items
    expect(items.map(item => item.enabled)).toEqual([true, true, true, true, true])
    view.unmount(); f.client.dispose()
  })

  it('通用 opens what every reminder shares', async () => {
    const { f, view } = await open()
    fireEvent.click(row(view, t('reminders.general.title')))
    expect(detailOf(view).textContent).toContain('shared')
    view.unmount(); f.client.dispose()
  })
})

/** The reminders in the last configuration sent. */
const sent = (f: ReturnType<typeof fixture>) => (f.messages.filter(message => /^(validate|apply)Config$/.test(message.type)).at(-1)!
  .payload as { config: { reminders: { items: { name: string; rule: unknown }[] } } }).config.reminders.items

describe('提醒 · the settings on the slab', () => {
  it('the title is the name: the pencil edits it in place, Enter keeps it and gives the focus back to the pencil', async () => {
    const { f, view } = await open()
    fireEvent.click(row(view, '睡觉'))
    // Nothing on the slab stands in a box of another colour.
    expect(detailOf(view).querySelector('.b-sheet, .b-card')).toBeNull()
    const pencil = () => within(detailOf(view)).getByRole('button', { name: `${t('action.rename.action')} 睡觉` })
    fireEvent.click(pencil())
    const box = within(detailOf(view)).getByRole('textbox', { name: t('reminders.name.label', { name: '睡觉' }) }) as HTMLInputElement
    expect([box.value, box.maxLength, document.activeElement === box]).toEqual(['睡觉', 40, true])
    // An emptied name is not one: nothing is written, the title is as it was.
    fireEvent.change(box, { target: { value: '  ' } })
    await act(async () => { fireEvent.keyDown(box, { key: 'Enter' }); await new Promise(done => setTimeout(done)) })
    expect(writes(f)).toEqual([])
    expect(document.activeElement).toBe(pencil())
    fireEvent.click(pencil())
    const again = within(detailOf(view)).getByRole('textbox')
    fireEvent.change(again, { target: { value: '早点睡' } })
    await act(async () => { fireEvent.keyDown(again, { key: 'Enter' }); await new Promise(done => setTimeout(done)) })
    expect(sent(f)[0].name).toBe('早点睡')
    view.unmount(); f.client.dispose()
  })

  it('the battery level never passes the level that arms it again', async () => {
    const { f, view } = await open()
    fireEvent.click(row(view, '电量低'))
    fireEvent.click(within(detailOf(view)).getByRole('slider', { name: t('reminders.battery.level.label') }))
    const box = within(detailOf(view)).getByRole('textbox')
    fireEvent.change(box, { target: { value: '40' } })
    await act(async () => { fireEvent.keyDown(box, { key: 'Enter' }) })
    expect(sent(f)[2].rule).toEqual({ battery: 40, rearm: 41 })
    view.unmount(); f.client.dispose()
  })
})

it('a long reading (「240 minutes」) makes its room by its longest value, a short one takes none', () => {
  const room = (row: React.ReactElement) => { const view = render(<PadProvider>{row}</PadProvider>); const at = view.container.querySelector<HTMLElement>('.b-opt-number')!.dataset.room; view.unmount(); return at }
  const minutes = (value: number) => <AmountRow title="离开" min={0} max={240} step={5} value={value} format={n => `${n} minutes`} onCommit={() => undefined} />
  expect([room(minutes(0)), room(minutes(15)), room(<AmountRow title="音量" unit="%" min={0} max={100} value={100} onCommit={() => undefined} />)]).toEqual(['longer', 'longer', undefined])
})

describe('ST-11 返回点', () => {
  it('back from Workshop: the reminder that went there is open; used once, also under StrictMode (main.tsx)', async () => {
    returnToReminder('focus', 'new')
    const first = await open(true)
    expect(row(first.view, '专注').getAttribute('aria-current')).toBeTruthy()
    expect(first.view.container.querySelector<HTMLElement>('[data-reminder]')!.dataset.reminder).toBe('focus')
    first.view.unmount(); first.f.client.dispose()
    const second = await open()
    expect(second.view.container.querySelector('[data-reminder]')).toBeNull()
    second.view.unmount(); second.f.client.dispose()
  })
})

it('ST-16 F4-04 starts, pauses and resets the same timer without writing configuration', async () => {
  const { f, view } = await open()
  fireEvent.click(row(view, '专注'))
  expect(detailOf(view).querySelector('output')!.textContent).toBe('25:00')
  const detail = within(detailOf(view))
  for (const action of ['start', 'pause', 'reset'] as const) {
    const label = t.of('reminders.timer', action + '.label', { name: '专注' })
    fireEvent.click(detail.getByRole('button', { name: label }))
    const index = f.messages.map(m => m.type).lastIndexOf('reminderTimer')
    expect(f.messages[index].payload).toEqual({ id: 'focus', action })
    const status = reminders()
    status.items[3].timer = { running: action === 'start', remaining: action === 'reset' ? 1500 : 1400 }
    await act(async () => f.reply(index, status))
  }
  expect(writes(f)).toEqual([])
  view.unmount(); f.client.dispose()
})
