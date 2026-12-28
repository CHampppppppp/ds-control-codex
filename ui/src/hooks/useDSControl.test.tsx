import { act, renderHook, waitFor } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { useDSControl } from './useDSControl'
import { plansIn } from '../core/keyPlans'
import { fixture } from '../test/setup'
describe('configuration drafts', () => {
  it('preserves edits on stale/BUSY, requires revision, and confirms destructive reread', async () => {
    const f = fixture(), confirm = vi.fn(() => false)
    const { result, unmount } = renderHook(() => useDSControl(f.client, confirm))
    await act(async () => f.initial())
    act(() => result.current.edit('slashText', 'draft'))
    let operation: Promise<void>; act(() => { operation = result.current.apply() })
    expect(f.messages.at(-1)?.payload).toMatchObject({ expectedRevision: f.envelope.revision, config: { slashText: 'draft' } })
    await act(async () => { f.reject(f.messages.length - 1, 'STALE_REVISION'); await operation })
    expect(result.current.draft?.slashText).toBe('draft'); expect(result.current.error?.code).toBe('STALE_REVISION')
    await act(async () => { await result.current.reread(); await result.current.reset(['keys']) })
    expect(confirm).toHaveBeenCalledTimes(2); expect(f.messages).toHaveLength(3)
    act(() => { operation = result.current.apply() })
    await act(async () => { f.reject(f.messages.length - 1, 'BUSY'); await operation })
    expect(result.current.dirty).toBe(true); expect(result.current.draft?.slashText).toBe('draft')
    unmount(); f.client.dispose()
  })
  it('design 13: refuses an edit the check turns down, saying why at its card, and never refuses a known problem twice', async () => {
    const f = fixture({ manualValidation: true }), { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    let edit: Promise<void>; act(() => { edit = result.current.editBinding('base.circle', null, { category: 'mouse', action: 'mouse_left', mode: 'tap', keyCodes: [], text: '' }) })
    await act(async () => { f.reply(f.messages.length - 1, { valid: false, fields: [{ path: '$.base.circle', message: '「○」与「✕」是同一个输入' }] }); await edit })
    expect(result.current.draft?.base.circle).toBe('none'); expect(result.current.dirty).toBe(false)
    expect(result.current.focus).toEqual({ path: 'base.circle', message: '「○」与「✕」是同一个输入' })
    act(() => { edit = result.current.editBinding('base.cross', null, { category: 'disabled', action: 'none', mode: 'tap', keyCodes: [], text: '' }) })
    await act(async () => { f.reply(f.messages.length - 1, { valid: true, fields: [] }); await edit })
    expect(result.current.draft?.base.cross).toBe('none'); expect(result.current.focus).toEqual({ path: 'base.cross' })
    unmount(); f.client.dispose()
  })
  it('keeps drafts across events, ignores old live samples, and never retransmits on remount', async () => {
    const f = fixture(); const first = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial()); act(() => first.result.current.edit('atText', 'kept'))
    act(() => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, config: { ...f.snapshot.config, revision: { ...f.envelope.revision, counter: 2 } } } }))
    expect(first.result.current.stale).toBe(true); expect(first.result.current.draft?.atText).toBe('kept')
    const live = { sampledAt: 1, buttons: ['cross'], sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 } }
    act(() => { f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, sequence: 2 } }); f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, buttons: [], sequence: 1 } }) })
    expect(first.result.current.activeValuesRef.current.buttonA).toBe(1)
    first.unmount(); const second = renderHook(() => useDSControl(f.client)); await act(async () => f.initial())
    expect(f.messages.map(message => message.type)).toEqual(['getConfig', 'getSnapshot', 'getConfig', 'getSnapshot'])
    second.unmount(); f.client.dispose()
  })
  it('debounces validation and retains invalid draft, resets with revision after confirmation', async () => {
    const f = fixture({ manualValidation: true }); const { result, unmount } = renderHook(() => useDSControl(f.client, () => true))
    await act(async () => f.initial()); act(() => result.current.edit('parameters.cursorSpeed', 'invalid'))
    await waitFor(() => expect(f.messages.at(-1)?.type).toBe('validateConfig'))
    await act(async () => f.reply(f.messages.length - 1, { valid: false, fields: [{ path: '$.parameters.cursorSpeed', message: '非法' }] }))
    expect(result.current.field('parameters.cursorSpeed')).toBe('非法'); expect(result.current.draft?.parameters.cursorSpeed).toBe('invalid')
    let reset: Promise<void>; await act(async () => { reset = result.current.reset(['input']) })
    expect(f.messages.at(-1)).toMatchObject({ type: 'resetBlocks', payload: { expectedRevision: f.envelope.revision, blocks: ['input'] } })
    await act(async () => { f.reply(f.messages.length - 1, { ...f.envelope, revision: { ...f.envelope.revision, counter: 2 } }); await reset })
    expect(result.current.dirty).toBe(false); expect(result.current.draft).toEqual(plansIn(f.envelope.config))
    unmount(); f.client.dispose()
  })
  it('cancels validation synchronously on pause and preserves dirty draft/revision across reopen', async () => {
    vi.useFakeTimers()
    const f = fixture({ manualValidation: true }), view = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    act(() => view.result.current.edit('slashText', 'unsaved'))
    expect(vi.getTimerCount()).toBe(1)
    act(() => { f.client.setActivity(false, 1); expect(vi.getTimerCount()).toBe(0) })
    const count = f.messages.length
    await act(async () => { await vi.advanceTimersByTimeAsync(10000) })
    expect(f.messages).toHaveLength(count)
    act(() => { f.client.setActivity(true, 2); f.client.setActivity(false, 1) })
    expect(f.messages.at(-1)?.type).toBe('getSnapshot')
    expect(f.messages.filter(message => message.type === 'getConfig')).toHaveLength(1)
    await act(async () => f.reply(f.messages.length - 1, { ...f.snapshot, config: { ...f.snapshot.config, revision: { ...f.envelope.revision, counter: 2 } } }))
    expect(view.result.current.draft?.slashText).toBe('unsaved')
    expect(view.result.current.dirty).toBe(true); expect(view.result.current.stale).toBe(true)
    await act(async () => { await vi.advanceTimersByTimeAsync(400) })
    expect(f.messages.at(-1)?.type).toBe('validateConfig')
    await act(async () => f.reply(f.messages.length - 1, { valid: true, fields: [] }))
    view.unmount(); f.client.dispose(); expect(vi.getTimerCount()).toBe(0)
  })
  it('asks with the page dialog before deleting a profile', async () => {
    const f = fixture()
    f.envelope.config.apps = { 'com.x': { base: { cross: 'copy' } } }
    const { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    let pending: Promise<void>; act(() => { pending = result.current.deleteProfile('com.x') })
    expect(result.current.question?.message).toContain('删除')
    await act(async () => { result.current.question!.answer(false); await pending })
    expect(result.current.fullDraft?.apps?.['com.x']).toBeDefined()
    act(() => { pending = result.current.deleteProfile('com.x') })
    await act(async () => { result.current.question!.answer(true); await pending })
    expect(result.current.question).toBeNull(); expect(result.current.fullDraft?.apps?.['com.x']).toBeUndefined()
    unmount(); f.client.dispose()
  })
})

describe('PROFILE-VIEW §20: a setting saved at once keeps the draft, field by field', () => {
  type Fixture = ReturnType<typeof fixture>
  type Loose = Record<string, unknown> & { haptics?: Record<string, unknown> }
  /** What native has saved after a change: the fixture's envelope with `change` made and the revision moved on. */
  const savedAs = (f: Fixture, counter: number, change: (config: Loose) => void) => {
    const next = structuredClone(f.envelope); change(next.config as unknown as Loose)
    return { ...next, revision: { ...next.revision, counter } }
  }
  const last = (f: Fixture, type: string) => f.messages.map(message => message.type).lastIndexOf(type)
  /** 手感 and strength changed on the 音圈 page: native writes `haptics.feel` / `.strength`, the page reads the file again. */
  async function strength(f: Fixture, model: { current: ReturnType<typeof useDSControl> }, saved: ReturnType<typeof savedAs>) {
    let call: Promise<void>; act(() => { call = model.current.setHaptics('rubber', 0.6) })
    await act(async () => { f.reply(last(f, 'setHaptics'), {}); await call })
    await act(async () => { f.reply(last(f, 'getConfig'), saved) })
  }
  const feel = (config: unknown) => (config as Loose).haptics?.bindings

  it('an unapplied feel survives a strength change, and 应用 sends both', async () => {
    const f = fixture(), { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    act(() => result.current.editDraft(previous => ({ ...previous, haptics: { ...previous.haptics, bindings: { 'base.cross': { cue: 'click' } } } })))
    await strength(f, result, savedAs(f, 2, config => { config.haptics = { feel: 'rubber', strength: 0.6 } }))
    expect(feel(result.current.fullDraft)).toEqual({ 'base.cross': { cue: 'click' } })
    expect(result.current.dirty).toBe(true)
    act(() => { void result.current.apply() })
    expect(f.messages.at(-1)?.payload).toMatchObject({ expectedRevision: { counter: 2 }, config: { haptics: { feel: 'rubber', strength: 0.6, bindings: { 'base.cross': { cue: 'click' } } } } })
    unmount(); f.client.dispose()
  })

  it('takes in what was saved elsewhere meanwhile (`dsctl`), so 应用 does not write over it', async () => {
    const f = fixture(), { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    act(() => result.current.edit('slashText', 'draft'))
    await strength(f, result, savedAs(f, 3, config => { config.haptics = { feel: 'rubber', strength: 0.6 }; config.atText = ' @agent' }))
    act(() => { void result.current.apply() })
    expect(f.messages.at(-1)?.payload).toMatchObject({ expectedRevision: { counter: 3 }, config: { slashText: 'draft', atText: ' @agent' } })
    unmount(); f.client.dispose()
  })

  it('stays on its old revision when something else changed what the draft changed, so 应用 is refused as stale', async () => {
    const f = fixture(), { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    act(() => result.current.edit('slashText', 'draft'))
    await strength(f, result, savedAs(f, 3, config => { config.haptics = { feel: 'rubber', strength: 0.6 }; config.slashText = ' /agent' }))
    expect(result.current.envelope?.revision.counter).toBe(1)
    expect(result.current.fullDraft?.slashText).toBe('draft')
    expect((result.current.fullDraft as unknown as Loose).haptics).toEqual({ feel: 'rubber', strength: 0.6 })
    act(() => { void result.current.apply() })
    expect(f.messages.at(-1)?.payload).toMatchObject({ expectedRevision: { counter: 1 } })
    unmount(); f.client.dispose()
  })

  it('a clean page simply takes the saved file', async () => {
    const f = fixture(), { result, unmount } = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    await strength(f, result, savedAs(f, 2, config => { config.haptics = { feel: 'rubber', strength: 0.6 }; config.atText = ' @agent' }))
    expect(result.current.fullDraft?.atText).toBe(' @agent'); expect(result.current.dirty).toBe(false)
    expect(result.current.envelope?.revision.counter).toBe(2)
    unmount(); f.client.dispose()
  })
})
