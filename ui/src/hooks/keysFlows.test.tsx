// ST-07 · 键位的工作流按 STAGE acceptance F1 走一遍（组合键、方案、绑定和 App 选择用的都是这些模型动作）：
// 新建、复制、切换、编辑、冲突修正、删除、放弃、应用和重启后回读。应用时送出去的配置和起点比，只有预期的字段变了；
// 一个 App 的规则不漏到别的 App 或全局。
import { act, renderHook } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { fixture } from '../test/setup'
import { useDSControl } from './useDSControl'
import { selectionFromAction } from '../bindings'
import type { Config } from '../contracts'

/** Every leaf that differs between two configs, as `a.b.c`; `editedAt` (the trash's and lists' clock) is left out, and
 * so is a key plan's `asRead` (XP-104: what the page read, kept beside the plan while editing and never written). */
function changed(before: unknown, after: unknown, at = ''): string[] {
  if (at.startsWith('editedAt') || at.endsWith('.asRead')) return []
  const object = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value)
  if (!object(before) || !object(after)) return JSON.stringify(before) === JSON.stringify(after) ? [] : [at]
  return [...new Set([...Object.keys(before), ...Object.keys(after)])].flatMap(key => changed(before[key], after[key], at ? `${at}.${key}` : key))
}

async function start(config?: (config: Config) => void) {
  const f = fixture()
  f.envelope.config.apps = { 'com.a': { base: { cross: 'copy' } } }
  f.envelope.config.triggers = { 'double:cross': 'copy' }
  config?.(f.envelope.config)
  const model = renderHook(() => useDSControl(f.client))
  await act(async () => f.initial())
  return { f, model, before: structuredClone(f.envelope.config) }
}
const sent = (f: ReturnType<typeof fixture>, type: string) => f.messages.filter(message => message.type === type).at(-1)!

describe('ST-07 键位 workflows: F1 end to end on the model', () => {
  it('create, copy, switch, edit, delete, then apply: only the expected fields change, no app leaks into another', async () => {
    const { f, model, before } = await start()
    const m = () => model.result.current
    // 新建 for an app (the App picker's pick), and it becomes the one edited.
    act(() => m().createProfile('com.b'))
    expect(m().profile).toBe('com.b')
    // 编辑 in that app: stop ✕ there (its own value), Global and com.a untouched.
    await act(async () => { await m().editBinding('base.cross', 'com.b', selectionFromAction('none', m().fullDraft!)) })
    // 复制 com.a to com.c, then 切换 back to Global.
    act(() => m().copyProfileTo('com.a', 'com.c'))
    expect(m().fullDraft!.apps!['com.c']).toEqual(m().fullDraft!.apps!['com.a'])
    act(() => m().setProfile(null))
    // A new combo in Global; 冲突修正: the same combo again is refused with why, the draft unchanged.
    let error: string | null = null
    await act(async () => { error = await m().placeCombo('double:circle', selectionFromAction('copy', m().fullDraft!)) })
    expect(error).toBeNull()
    await act(async () => { error = await m().placeCombo('double:circle', selectionFromAction('copy', m().fullDraft!)) })
    expect(error, 'an existing combo is not overwritten').toBeTruthy()
    // 删除 the copy (asked first).
    let pending: Promise<void>
    act(() => { pending = m().deleteProfile('com.c') })
    await act(async () => { m().question!.answer(true); await pending })
    // 应用: the config sent differs from the start only where it was meant to.
    await act(async () => { void m().apply() })
    const config = sent(f, 'applyConfig').payload.config as Config
    // The new profile, the new combo, and the shortcut it plays (a keyboard action is kept as a `binding:` macro).
    expect(changed(before, config).sort()).toEqual(['apps.com.b', 'macros.binding:1', 'triggers.double:circle'])
    expect(config.apps!['com.b']).toEqual({ base: { cross: 'none' } })
    expect(config.triggers!['double:circle']).toBe('binding:1')
    expect(config.apps!['com.a'], 'com.a is not touched by com.b or the copy').toEqual(before.apps!['com.a'])
    expect(config.base, 'Global keys untouched by the app edits').toEqual(before.base)
    model.unmount(); f.client.dispose()

    // 重启后回读: a new window reads what native saved, the same profiles and combo.
    const again = await start(config => Object.assign(config, structuredClone(sent(f, 'applyConfig').payload.config as Config)))
    expect(changed(sent(f, 'applyConfig').payload.config, again.model.result.current.fullDraft)).toEqual([])
    again.model.unmount(); again.f.client.dispose()
  })

  // Issue 32: like the reminders' switch, at once and beside what is not applied yet.
  it('停用一个方案: takes effect at once, without the other edits; refused, it goes back', async () => {
    const { f, model } = await start()
    const m = () => model.result.current
    await act(async () => { await m().editBinding('base.cross', 'com.a', selectionFromAction('none', m().fullDraft!)) })
    await act(async () => { void m().setProfileEnabled('com.a', false) })
    const config = sent(f, 'applyConfig').payload.config as Config
    expect(config.apps!['com.a']).toEqual({ base: { cross: 'copy' }, enabled: false })
    expect(m().fullDraft!.apps!['com.a'].enabled).toBe(false)
    expect(m().fullDraft!.apps!['com.a'].base!.cross).toBe('none')
    await act(async () => { f.reject(f.messages.map(message => message.type).lastIndexOf('applyConfig'), 'BUSY') })
    expect(m().fullDraft!.apps!['com.a']).toEqual({ base: { cross: 'none' } })
    // A profile not applied yet only changes the draft.
    const count = f.messages.filter(message => message.type === 'applyConfig').length
    act(() => m().createProfile('com.new'))
    await act(async () => { await m().setProfileEnabled('com.new', false) })
    expect(m().fullDraft!.apps!['com.new']).toEqual({ enabled: false })
    expect(f.messages.filter(message => message.type === 'applyConfig').length).toBe(count)
  })

  it('放弃: reading the file again (after asking) drops the draft, profiles and combos as they were', async () => {
    const { f, model, before } = await start()
    const m = () => model.result.current
    act(() => m().createProfile('com.b'))
    await act(async () => { await m().placeCombo('double:circle', selectionFromAction('copy', m().fullDraft!)) })
    expect(m().changes).toBeGreaterThan(0)
    let pending: Promise<void>
    act(() => { pending = m().reread() })
    await act(async () => { m().question!.answer(true) })
    await act(async () => { f.initial(); await pending })
    expect(changed(before, m().fullDraft)).toEqual([])
    expect(f.messages.some(message => message.type === 'applyConfig'), 'nothing was written').toBe(false)
    model.unmount(); f.client.dispose()
  })
})
