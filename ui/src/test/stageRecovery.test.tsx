// ST-16A/B. Use the real model, pages and bridge. The fixture has no file, network or microphone access.
import { act, fireEvent, renderHook, screen, waitFor, within } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { t } from '../i18n'
import { defaultLook, mainWheel } from '../contracts/wheel'
import { specOf } from '../wheel/wheels'
import { frame, mountApp, stageFixture } from './padRig'

async function model() {
  const f = stageFixture()
  f.snapshot.memo!.pending = ['a','b'].map(id => ({ id, time: '09:30', stamp: '2026', seconds: 5, state: 'failed', text: null, error: 'retry' }))
  const { result } = renderHook(() => useDSControl(f.client))
  await frame()
  return { f, result }
}
describe('ST-16 失败与恢复', () => {
  it('F1-06/08 rejects invalid and failed macro saves, retries with the original revision and tests the saved plan', async () => {
    const { f, result } = await model()
    const plan = { steps: [{ text: 'hello' }] }
    const save = (name: string) => result.current.saveMacro(null, plan, name)
    const original = structuredClone(f.envelope.revision)
    await act(async () => { expect(await save('bad.name')).toBeTruthy() })
    expect(f.messages.some(m => m.type === 'applyConfig')).toBe(false)
    f.failures.add('applyConfig')
    await act(async () => { expect(await save('hello')).toBe('操作失败') })
    expect(f.envelope.config.macros['user:hello']).toBeUndefined()
    f.failures.clear()
    await act(async () => { expect(await save('hello')).toBeNull() })
    expect(f.messages.filter(m => m.type === 'applyConfig').map(m => m.payload.expectedRevision)).toEqual([original, original])
    expect(f.envelope.config.macros['user:hello']).toEqual(plan)
    f.answers.testMacro = () => ({ failedStep: 1 })
    await act(async () => { expect(await result.current.testMacro(plan)).toEqual({ failedStep: 1 }) })
    expect(f.messages.find(m => m.type === 'testMacro')?.payload).toEqual({ macro: plan })
    f.client.dispose()
  })

  it('F3-08 retry keeps other recordings, save failure preserves pending and success removes only one', async () => {
    const { f, result } = await model()
    const pending = () => result.current.snapshot?.memo?.pending
    const save = () => result.current.finishMemo('a', 'title', 'text', ['tag'])
    f.failures.add('retryMemo')
    await act(async () => { await result.current.retryMemo('a') })
    expect(result.current.error).toBeTruthy()
    f.failures.clear()
    await act(async () => { await result.current.retryMemo('a') })
    expect(pending()?.map(x => x.state)).toEqual(['processing', 'failed'])
    expect(result.current.error).toBeNull()
    f.failures.add('finishMemo')
    await act(async () => { expect(await save()).toBeNull() })
    expect(pending()?.map(x => x.id)).toEqual(['a','b'])
    f.failures.clear()
    f.answers.finishMemo = () => ({ file: '/notes/test.md' })
    await act(async () => { expect(await save()).toEqual({ name: 'test.md', note: null }) })
    expect(pending()?.map(x => x.id)).toEqual(['b'])
    expect(f.messages.filter(m => m.type === 'finishMemo').every(m => !('repository' in m.payload))).toBe(true)
    f.client.dispose()
  })

  it('F3-10 keeps the folder on failure and clears the warning on retry', async () => {
    const { f, result } = await model()
    f.failures.add('setMemoFolder')
    await act(async () => { await result.current.setMemoFolder() })
    expect(result.current.snapshot?.memo?.folder).toBe('/notes')
    expect(result.current.error).toBeTruthy()
    f.failures.clear()
    f.answers.setMemoFolder = () => ({ ...f.snapshot.memo, folder: '/new' })
    await act(async () => { await result.current.setMemoFolder() })
    expect(result.current.snapshot?.memo?.folder).toBe('/new')
    expect(result.current.error).toBeNull()
    f.client.dispose()
  })

  it('F3-04/05/06 sends only the explicit repository and keeps retrying independent of writes', async () => {
    const { f, result } = await model()
    const calls = [
      ['retryMemoTidy', () => result.current.retryMemoTidy()],
      ['retranscribeMemo', () => result.current.retranscribeMemo('note.md')],
      ['raiseIssue', () => result.current.raiseIssue('note.md','one')],
    ] as const
    for (const [type, send] of calls) {
      f.failures.add(type)
      await act(async () => { await send() })
      expect(result.current.error).toBeTruthy()
      f.failures.clear()
      f.answers[type] = () => ({ retrying: ['note.md'] })
      await act(async () => { await send() })
      expect(result.current.error).toBeNull()
      expect(f.messages.filter(m => m.type === type)).toHaveLength(2)
    }
    expect(f.messages.filter(m => m.type === 'raiseIssue').map(m => m.payload)).toEqual(Array(2).fill({ name: 'note.md', repository: 'one' }))
    expect(f.messages.some(m => m.type === 'saveMemo')).toBe(false)
    f.client.dispose()
  })

  it('F8-04/05 F9-10 reconnect and audio recovery after a refusal', async () => {
    const { f, result } = await model()
    f.answers.setHandoff = () => ({ enabled: true, edge: 'right', target: 'local', peer: null })
    f.answers.reconnectHandoff = () => ({ enabled: true, edge: 'right', target: 'local', peer: 'B' })
    await act(async () => { expect(await result.current.setHandoff(null, 'right')).toBe(true) })
    f.failures.add('reconnectHandoff')
    await act(async () => { expect(await result.current.reconnectHandoff()).toBe(false) })
    expect(result.current.snapshot?.handoff?.peer).toBeNull()
    f.failures.clear()
    await act(async () => { expect(await result.current.reconnectHandoff()).toBe(true) })
    expect(result.current.snapshot?.handoff?.peer).toBe('B')
    f.failures.add('restartAudio')
    await act(async () => { await result.current.restartAudio() })
    expect(result.current.error).toBeTruthy()
    f.failures.clear()
    f.answers.restartAudio = () => ({ enabled: false })
    f.answers.setMicLock = () => ({ enabled: true, fallback: 'test' })
    await act(async () => { await result.current.restartAudio(); await result.current.setMicLock(true, 'test') })
    expect(result.current.error).toBeNull()
    expect(result.current.snapshot?.microphone?.fallback).toBe('test')
    f.client.dispose()
  })
})

describe('ST-16 入口与返回', () => {
  it('F0-16 help returns focus to the button', async () => {
    const f = stageFixture()
    f.snapshot.handoff = { enabled: true, edge: 'right', target: 'local', peer: null, computers: [{ key: '', name: 'Air', named: false, symbol: 'house', slot: 'up', own: true, online: true, here: true }] }
    const rig = await mountApp(f)
    await rig.open('设置', '多机切换')
    const trigger = document.querySelector<HTMLButtonElement>('.b-opt-group-title .b-help-mark')!
    trigger.focus()
    fireEvent.click(trigger)
    const dialog = await screen.findByRole('dialog')
    fireEvent.click(within(dialog).getByText(t('help.done.action')))
    await waitFor(() => expect(dialog.isConnected).toBe(false))
    expect(document.activeElement).toBe(trigger)
    rig.client.dispose()
  })

  it('F2-07 writes only the changed appearance, then restores the original', async () => {
    const f = stageFixture()
    const rig = await mountApp(f)
    await rig.open('装备栏')
    fireEvent.click(screen.getByText(t('wheel.page.settings.name')))
    const dialog = within(await screen.findByRole('dialog'))
    fireEvent.click(dialog.getByText(t('wheel.look.labels.always.name')))
    await frame()
    expect(specOf(f.envelope.config, mainWheel).look).toEqual({ ...defaultLook, labels: 'always' })
    fireEvent.click(dialog.getByText(t('wheel.look.reset.action')))
    await frame()
    expect(specOf(f.envelope.config, mainWheel).look).toEqual(defaultLook)
    rig.client.dispose()
  })

  it('F2-11 / F8-07 the actual gesture button opens the input settings section', async () => {
    const f = stageFixture()
    Object.assign(f.envelope.config, { wheels: { main: { open: 'gesture' } } })
    const rig = await mountApp(f)
    await rig.open('装备栏')
    fireEvent.click(within(document.querySelector('main')!).getByText(t('wheel.page.settings.name')))
    fireEvent.click(within(await screen.findByRole('dialog')).getByText(t('wheel.settings.open.gesture.action')))
    await frame()
    expect(document.querySelector('[data-pad-sections] [aria-selected=true]')?.textContent).toBe('光标与按键')
    expect(document.querySelector('dialog[open]')).toBeNull()
    rig.client.dispose()
  })
})

it('F3-08 closing a pending note that cannot save leaves it editable and retryable', async () => {
  const f = stageFixture()
  f.snapshot.memo!.pending = [{ id: 'a', time: '09:30', stamp: '2026', seconds: 5, state: 'ready', text: 'draft', error: null }]
  f.failures.add('finishMemo')
  const rig = await mountApp(f)
  const dialog = screen.getByRole('dialog')
  const save = within(dialog).getByText(t('action.save.action'))
  fireEvent.click(save)
  fireEvent.click(save)
  await frame()
  expect(f.messages.filter(m => m.type === 'finishMemo')).toHaveLength(1)
  expect(screen.getByRole('dialog')).toBe(dialog)
  fireEvent(dialog, new Event('cancel', { cancelable: true }))
  await waitFor(() => expect(f.messages.filter(m => m.type === 'finishMemo')).toHaveLength(2))
  await frame()
  const retry = screen.getByRole('dialog')
  expect(retry.hasAttribute('data-closing')).toBe(false)
  f.failures.clear()
  f.answers.finishMemo = () => ({ file: '/notes/test.md' })
  fireEvent.click(within(retry).getByText(t('action.save.action')))
  await frame()
  expect(screen.queryByRole('dialog')).toBeNull()
  expect(f.messages.filter(m => m.type === 'finishMemo').map(m => m.payload.text)).toEqual(['draft', 'draft', 'draft'])
  rig.client.dispose()
})

it('F0-14 notices hold only notices and return to the previous page; the credits are in 设置 › 通用', async () => {
  const rig = await mountApp(stageFixture())
  await rig.open('装备栏')
  const bell = document.querySelector<HTMLButtonElement>('.tb-count')!
  fireEvent.click(bell)
  await frame()
  for (const key of ['diagnostics.title', 'topbar.reload.action', 'factoryReset.title', 'about.title'] as const) expect(screen.queryByText(t(key))).toBeNull()
  fireEvent.click(bell)
  await frame()
  expect(document.querySelector('[data-pad-page]')?.getAttribute('data-pad-page')).toBe('wheel')
  await rig.open('设置', '通用')
  fireEvent.click(document.querySelector('[data-setting="maintenance.about"]')!)
  await frame()
  expect(screen.getByText(t('attribution.offline.status'))).toBeTruthy()
  expect(screen.getByText(t('about.licenses.label'))).toBeTruthy()
  rig.client.dispose()
})
