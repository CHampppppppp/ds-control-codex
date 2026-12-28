// ST-11 · 提醒 ↔ 工坊, the whole App on the controller: a rule's 「新建语音」 or 「编辑」 goes to 语音剪辑, the saved voice comes
// back to that rule and no other, the focus with it; giving up, a failed save, a failed write, a rule deleted meanwhile
// and other tools' unsaved work each on their own.
import { act, fireEvent, screen } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { maxVoices, type ReminderItem } from '../contracts/reminders'
import type { DSControlModel } from '../hooks/useDSControl'
import { forgetSections } from '../blocks'
import { forgetReturn } from '../components/RemindersPanel'
import { accessibleName, cueProblems, leftovers, mountApp, standing, type PadRig } from '../test/padRig'
import { unsavedQuestion } from '../workshop/unsaved'
import { workshopFixture } from '../workshop/testing'
import { bindVoice, freeVoiceName } from './bindVoice'
import { t } from '../i18n'

vi.mock('../components/DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))

beforeEach(() => { forgetSections(); forgetReturn() })

const settle = (ms = 30) => act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) })
const water = 'assets/voice/喝水.wav'
type Fixture = ReturnType<typeof workshopFixture>
const page = () => document.querySelector<HTMLElement>('[data-pad-page]')!.dataset.padPage
const stop = (name: string) => [...document.querySelectorAll<HTMLElement>('[data-pad-page] button, [data-pad-page] [role="button"], [data-pad-page] input')]
  .find(element => accessibleName(element) === name && !element.closest('[hidden]'))
const here = () => standing() && accessibleName(standing()!)
const voicesOf = (f: Fixture, id: string) => f.currentItems().find(item => item.id === id)!.voices.map(voice => voice.path)
const applies = (f: Fixture) => f.messages.filter(message => message.type === 'applyConfig').length
const events = (f: Fixture) => f.messages.filter(message => message.type === 'workshopEvent').map(message => message.payload.name)

/** 提醒, on the second reminder (起身, `stand`): never the first, so a default to the first would show. */
async function start(prepare?: (f: Fixture) => void): Promise<{ f: Fixture; rig: PadRig }> {
  const f = workshopFixture()
  prepare?.(f)
  const rig = await mountApp(f as never)
  await settle()
  await rig.open(t('app.tab.reminders.name'))
  rig.mode(); await rig.pad('down')
  await press(rig, '起身')
  await settle()
  return { f, rig }
}
/** ✕ on the control of this name. */
async function press(rig: PadRig, name: string) {
  const target = stop(name)
  if (!target) throw new Error(`no ${name}: ${[...document.querySelectorAll('[data-pad-page] button')].map(accessibleName).join(' | ')}`)
  act(() => target.focus())
  const cues = await rig.press('confirm')
  await settle()
  return cues
}
const make = (rig: PadRig, name = '起身') => press(rig, t('reminders.voice.new.label', { name }))
async function record(rig: PadRig) {
  await press(rig, t('voice.record.action')); await press(rig, t('voice.record.stop.action'))
}
const nameField = () => screen.getByRole('textbox', { name: t('voice.name.label') }) as HTMLInputElement
/** 起身 with these voices, in the App's list. */
const withVoices = (...paths: string[]) => (f: Fixture) => {
  f.snapshot.reminders!.items.find(item => item.id === 'stand')!.voices = paths.map(path => ({ path, enabled: true }))
  f.voices.push(...paths.filter(path => path.startsWith('assets/')).map(path => ({ path, name: path.split('/').pop()!.replace('.wav', ''), seconds: 3, project: true })))
}
/** The rule is deleted elsewhere (`dsctl`, a reread). */
const deleteRule = (f: Fixture, id: string) => act(() => {
  f.snapshot.reminders!.items = f.snapshot.reminders!.items.filter(item => item.id !== id)
  f.client.receive({ version: 1, type: 'status', payload: structuredClone(f.snapshot) })
})
/** 扳机 with one point of the curve moved: unsaved. */
async function dirtyTrigger(rig: PadRig) {
  act(() => screen.getByRole('tab', { name: t('workshop.tool.trigger.name') }).click())
  await settle()
  const curve = document.querySelector<HTMLElement>('.trigger-curve')!
  act(() => curve.focus())
  await rig.pad('confirm'); await rig.pad('up'); await rig.pad('confirm')
  await settle()
  act(() => screen.getByRole('tab', { name: t('workshop.tool.voice.name') }).click())
  await settle()
}

describe('ST-11 提醒 ↔ 工坊：成功', () => {
  it('新录一条：手柄走完往返，写进发起的规则，焦点落在新语音的开关上', async () => {
    const { f, rig } = await start(withVoices('builtin:water'))
    const before = structuredClone(f.currentItems())
    expect(cueProblems(await make(rig))).toBeNull()
    expect(page()).toBe('workshop')
    expect(screen.getByText(t('reminders.voice.workshop.hint', { name: '起身' }))).toBeTruthy()
    expect(nameField().value).toBe('起身')
    expect(here()).toBe(t('voice.record.action'))
    await rig.pad('confirm'); await settle()
    expect(here()).toBe(t('voice.record.stop.action'))
    await rig.pad('confirm'); await settle()
    // △ saves from wherever the focus is.
    await rig.pad('primary'); await settle(80)

    expect(page()).toBe('reminders')
    const path = 'assets/voice/起身.wav'
    expect(voicesOf(f, 'stand')).toEqual(['builtin:water', path])
    // Everything else as it was: the other rule, this rule's order and settings, the voice it had.
    expect(f.currentItems().find(item => item.id === 'water')!.voices).toEqual(before.find(item => item.id === 'water')!.voices)
    expect(f.currentItems().find(item => item.id === 'stand')).toMatchObject({ order: before[1].order, rule: before[1].rule })
    expect(here()).toBe(t('reminders.voice.switch.label', { name: '起身' }))
    expect(standing()!.closest('[data-reminder]')!.getAttribute('data-reminder')).toBe('stand')
    expect(leftovers()).toEqual([])
    expect(events(f).filter(name => name === 'workshop-saved')).toHaveLength(1)
    expect(screen.getByText(t('reminders.voice.bound.status', { name: '起身' }))).toBeTruthy()

    // It is a voice like any other: tried by its own path, switched, removed alone.
    await press(rig, t('reminders.voice.try.label', { name: '起身' }))
    expect(f.messages.filter(message => message.type === 'testReminder').at(-1)!.payload).toEqual({ id: 'stand', voice: path })
    const rule = () => f.currentItems().find(item => item.id === 'stand')!
    for (const enabled of [false, true]) {
      fireEvent.click(screen.getAllByRole('switch', { name: t('reminders.voice.switch.label', { name: '起身' }) }).at(-1)!)
      await settle()
      expect(rule().voices.find(voice => voice.path === path)?.enabled).toBe(enabled)
    }
    for (const order of ['rotate', 'shuffle'] as const) {
      const group = document.querySelector('[data-reminder="stand"]')!
      fireEvent.click(screen.getAllByText(t(`reminders.order.${order}.name`)).find(el => group.contains(el))!)
      await settle()
      expect(rule().order).toBe(order)
    }
    await press(rig, t('reminders.voice.delete.label', { name: '起身' }))
    expect(voicesOf(f, 'stand')).toEqual(['builtin:water'])
    f.client.dispose()
  })

  it('没有任何素材时也能新建；第二条自动换名，不覆盖第一条', async () => {
    const { f, rig } = await start(f => { f.snapshot.reminders!.builtinVoices = [] })
    expect(stop(t('reminders.voice.add.label', { name: '起身' }))).toBeUndefined()
    for (const name of ['起身', '起身 2']) {
      await make(rig)
      expect(nameField().value).toBe(name)
      await record(rig); await rig.pad('primary'); await settle(80)
      expect(page()).toBe('reminders')
    }
    expect(voicesOf(f, 'stand')).toEqual(['assets/voice/起身.wav', 'assets/voice/起身 2.wav'])
    f.client.dispose()
  })

  it('编辑已有：打开那一条，存回同名不问也不重复，焦点回到它', async () => {
    const { f, rig } = await start(withVoices(water, 'builtin:water'))
    expect(stop(t('reminders.voice.edit.label', { name: t('reminders.voice.builtin.name', { name: t('reminders.builtin.water.name') }) }))).toBeUndefined()
    f.state.opened = { ...f.state.opened, name: '喝水' }
    await press(rig, t('reminders.voice.edit.label', { name: '喝水' }))
    expect(f.messages.filter(message => message.type === 'workshopOpen').at(-1)!.payload).toEqual({ path: water })
    expect(nameField().value).toBe('喝水')
    expect(standing()!.closest('.workshop-voice-canvas')).toBeTruthy()
    await rig.pad('primary'); await settle(80)
    expect(document.querySelector('dialog')).toBeNull()
    expect(voicesOf(f, 'stand')).toEqual([water, 'builtin:water'])
    expect(here()).toBe(t('reminders.voice.switch.label', { name: '喝水' }))
    f.client.dispose()
  })

  it('改成已有的名字：先问；答否什么都不存', async () => {
    const { f, rig } = await start(withVoices(water))
    await make(rig); await record(rig)
    fireEvent.change(nameField(), { target: { value: '喝水' } })
    await rig.pad('primary'); await settle()
    expect(screen.getByText(t('voice.replace.question', { name: '喝水' }))).toBeTruthy()
    await rig.pad('back'); await settle()
    expect(f.messages.some(message => message.type === 'workshopSave')).toBe(false)
    expect(page()).toBe('workshop')
    f.client.dispose()
  })
})

describe('ST-11 提醒 ↔ 工坊：放弃', () => {
  it('没改就返回：不问，不写配置，焦点回到「新建语音」', async () => {
    const { f, rig } = await start()
    await make(rig); await press(rig, t('workshop.back.action'))
    expect(page()).toBe('reminders')
    expect(applies(f)).toBe(0)
    expect(here()).toBe(t('reminders.voice.new.label', { name: '起身' }))
    f.client.dispose()
  })

  it('录了再返回：问一次；答否留下，答是回到提醒，规则不变', async () => {
    const { f, rig } = await start(withVoices(water))
    const before = structuredClone(f.currentItems())
    await press(rig, t('reminders.voice.edit.label', { name: '喝水' }))
    await record(rig)
    await press(rig, t('workshop.back.action'))
    expect(screen.getByText(unsavedQuestion([t('workshop.tool.voice.name')]))).toBeTruthy()
    await rig.pad('back'); await settle()
    expect(page()).toBe('workshop')
    await press(rig, t('workshop.back.action'))
    act(() => screen.getByRole('button', { name: t('action.confirm.action') }).click()); await settle()
    expect(page()).toBe('reminders')
    expect(applies(f)).toBe(0)
    expect(f.currentItems()).toEqual(before)
    expect(here()).toBe(t('reminders.voice.edit.label', { name: '喝水' }))
    f.client.dispose()
  })

  it('按页签离开：下次开提醒页还在这条规则，但不抢焦点', async () => {
    const { f, rig } = await start()
    await make(rig)
    await rig.open(t('app.tab.settings.name')); await rig.open(t('app.tab.reminders.name'))
    expect(document.querySelector('[data-reminder]')!.getAttribute('data-reminder')).toBe('stand')
    expect(standing()!.getAttribute('role')).toBe('tab')
    f.client.dispose()
  })
})

describe('ST-11 提醒 ↔ 工坊：失败', () => {
  it('保存失败：留在工坊，说原因，一个 save-failed，规则不变；再存就回去', async () => {
    const { f, rig } = await start()
    await make(rig); await record(rig)
    f.failures.add('workshopSave')
    await rig.pad('primary'); await settle()
    expect(page()).toBe('workshop')
    expect(screen.getByText('操作失败')).toBeTruthy()
    expect(events(f).filter(name => name === 'workshop-save-failed')).toHaveLength(1)
    expect(applies(f)).toBe(0)
    f.failures.clear()
    await rig.pad('primary'); await settle(80)
    expect(page()).toBe('reminders')
    expect(voicesOf(f, 'stand')).toEqual(['assets/voice/起身.wav'])
    f.client.dispose()
  })

  it('语音已存但写提醒失败：说清，留下；重试不把自己刚存的当成别人的', async () => {
    const { f, rig } = await start()
    await make(rig); await record(rig)
    f.failures.add('applyConfig')
    await rig.pad('primary'); await settle()
    expect(page()).toBe('workshop')
    expect(screen.getByText(t('reminders.voice.bind.error'))).toBeTruthy()
    expect(voicesOf(f, 'stand')).toEqual([])
    f.failures.clear()
    await rig.pad('primary'); await settle(80)
    expect(page()).toBe('reminders')
    expect(voicesOf(f, 'stand')).toEqual(['assets/voice/起身.wav'])
    f.client.dispose()
  })

  it('调用方被删：说明并带提示，不落到第一条；另选一条就加进那一条并回到它', async () => {
    const { f, rig } = await start(f => { f.snapshot.reminders!.items.push({ ...structuredClone(f.snapshot.reminders!.items[0]), id: 'rest', name: '休息', label: '休息' }) })
    await make(rig); await record(rig)
    deleteRule(f, 'stand'); await settle()
    expect(screen.getByText(t('reminders.voice.gone.error'))).toBeTruthy()
    expect(events(f).filter(name => name === 'workshop-save-failed')).toHaveLength(1)
    // Saved without choosing: only the file; no rule gets it.
    await rig.pad('primary'); await settle()
    expect(page()).toBe('workshop'); expect(applies(f)).toBe(0)
    act(() => screen.getByRole('combobox', { name: t('voice.bind.label') }).focus())
    await rig.pad('confirm'); await settle()
    act(() => screen.getByRole('option', { name: '休息' }).click()); await settle()
    await rig.pad('primary'); await settle(80)
    expect(page()).toBe('reminders')
    expect(voicesOf(f, 'rest')).toEqual(['assets/voice/起身.wav'])
    expect(voicesOf(f, 'water')).toEqual([])
    expect(standing()!.closest('[data-reminder]')!.getAttribute('data-reminder')).toBe('rest')
    f.client.dispose()
  })

  it('调用方被删后放弃：回提醒页，停在开着的那一行', async () => {
    const { f, rig } = await start()
    await make(rig); deleteRule(f, 'stand'); await settle()
    await press(rig, t('workshop.back.action'))
    expect(page()).toBe('reminders')
    expect(here()).toBe('喝水')
    expect(applies(f)).toBe(0)
    f.client.dispose()
  })
})

describe('ST-11 带结果关闭时，其他工具有未保存内容', () => {
  it('语音先加进提醒，再问；答否留在工坊，未保存的还在，不再带「返回」', async () => {
    const { f, rig } = await start()
    await make(rig); await dirtyTrigger(rig); await record(rig)
    await rig.pad('primary'); await settle(80)
    expect(voicesOf(f, 'stand')).toEqual(['assets/voice/起身.wav'])
    // Only 扳机 is named: the voice was just saved.
    expect(screen.getByText(unsavedQuestion([t('workshop.tool.trigger.name')]))).toBeTruthy()
    expect(events(f).filter(name => name === 'workshop-saved')).toHaveLength(1)
    await rig.pad('back'); await settle()
    expect(page()).toBe('workshop')
    expect(stop(t('workshop.back.action'))).toBeUndefined()
    // Still unsaved, so leaving by a tab asks for it alone.
    await rig.open(t('app.tab.reminders.name'))
    expect(screen.getByText(unsavedQuestion([t('workshop.tool.trigger.name')]))).toBeTruthy()
    f.client.dispose()
  })

  it('答是：回到提醒的新语音', async () => {
    const { f, rig } = await start()
    await make(rig); await dirtyTrigger(rig); await record(rig)
    await rig.pad('primary'); await settle(80)
    act(() => screen.getByRole('button', { name: t('action.confirm.action') }).click()); await settle(80)
    expect(page()).toBe('reminders')
    expect(here()).toBe(t('reminders.voice.switch.label', { name: '起身' }))
    f.client.dispose()
  })
})

describe('ST-11 bindVoice / freeVoiceName', () => {
  it('满 16 条时报错，不假装加上；已有的那条照常', async () => {
    const f = workshopFixture(), applyParameter = vi.fn(async (_path: string, _value: unknown) => true)
    const item = f.snapshot.reminders!.items[1]
    item.voices = Array.from({ length: maxVoices }, (_, i) => ({ path: `assets/voice/${i}.wav`, enabled: i > 0 }))
    const model = { envelope: f.envelope, snapshot: f.snapshot, applyParameter } as unknown as DSControlModel
    await expect(bindVoice(model, 'stand', water)).rejects.toThrow(t('reminders.voice.full.error', { max: maxVoices }))
    expect(applyParameter).not.toHaveBeenCalled()
    await bindVoice(model, 'stand', 'assets/voice/0.wav')
    // Turned off stays off.
    expect((applyParameter.mock.calls[0][1] as ReminderItem[])[1].voices).toEqual(item.voices)
    f.client.dispose()
  })
  it('空名、非法字符、大小写和重名', () => {
    expect(freeVoiceName('喝水', [])).toBe('喝水')
    expect(freeVoiceName('Tea', ['assets/voice/tea.wav', 'assets/voice/TEA 2.wav'])).toBe('Tea 3')
    expect(freeVoiceName('.上午/下午', [])).toBe('上午 下午')
    expect(freeVoiceName('??', [])).toBe('')
    expect([...freeVoiceName('长'.repeat(60), [])]).toHaveLength(36)
  })
})
