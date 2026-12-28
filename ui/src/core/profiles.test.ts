import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { configFile, profileOff, setProfileOn, copyBindings, copyProfile, moveProfile, effective, macroUses, overridden, profileFile, readConfigFile, readProfileFile, removeLayer, removeMacro, selfApp, withSelf, withoutSelf, writeLayer } from './profiles'

const global: Config = {
  schemaVersion: 1, base: { cross: 'mouse_left', r2: 'none' }, macro: { cross: 'paste' },
  macros: {}, parameters: { cursorSpeed: 1600, idleSleepMinutes: 15 }, slashText: ' /', atText: ' @',
}

describe('app layer is a thin diff over Global', () => {
  it('stores only differences, and follows later Global changes', () => {
    let config = writeLayer(global, 'com.x', 'base.r2', 'cmd_tab')
    config = writeLayer(config, 'com.x', 'base.cross', 'mouse_left')   // same as Global → not stored
    expect(config.apps).toEqual({ 'com.x': { base: { r2: 'cmd_tab' } } })
    config = { ...config, base: { ...config.base, cross: 'copy' } }
    expect(effective(config, 'com.x').base).toEqual({ cross: 'copy', r2: 'cmd_tab' })
    expect(overridden(config, 'com.x', 'base.r2')).toBe(true)
    expect(overridden(config, 'com.x', 'base.cross')).toBe(false)
    config = writeLayer(config, 'com.x', 'returnGuard', 'user:发送')        // a top-level value is layered too
    expect(effective(config, 'com.x').returnGuard).toBe('user:发送'); expect(effective(config, null).returnGuard).toBeUndefined()
  })
  it('reverting an item restores Global and prunes empty sections', () => {
    const config = removeLayer(writeLayer(global, 'com.x', 'parameters.cursorSpeed', 900), 'com.x', 'parameters.cursorSpeed')
    expect(config.apps).toEqual({ 'com.x': {} })
    expect(effective(config, 'com.x').parameters.cursorSpeed).toBe(1600)
  })
  it('copies bindings between profiles and round-trips a profile file', () => {
    let config = writeLayer(writeLayer(global, 'com.a', 'base.r2', 'cmd_tab'), 'com.a', 'parameters.cursorSpeed', 900)
    config = writeLayer(config, 'com.b', 'macro.cross', 'copy')
    config = copyBindings(config, 'com.a', 'com.b')
    expect(config.apps!['com.b']).toEqual({ base: { r2: 'cmd_tab' } })
    expect(copyBindings(config, null, 'com.b').apps!['com.b']).toEqual({})
    const file = readProfileFile(JSON.parse(JSON.stringify(profileFile(config, 'com.a', 'A'))))
    expect(file?.layer).toEqual(config.apps!['com.a'])
    expect(readProfileFile({ dsControlProfile: 1, app: 'x', layer: { macros: {} } })).toBeNull()
  })
  it('exports the whole setup as differences from the defaults and reads it back (design 16)', () => {
    const config = writeLayer({ ...structuredClone(global), base: { ...global.base, cross: 'copy' } }, 'com.a', 'base.r2', 'cmd_tab')
    const file = JSON.parse(JSON.stringify(configFile(config, global)))
    expect(file.config).toEqual({ base: { cross: 'copy' }, apps: { 'com.a': { base: { r2: 'cmd_tab' } } } })
    expect(readConfigFile(file, global)).toEqual(config)
    expect(readConfigFile(profileFile(config, 'com.a', 'A'), global)).toBeNull()   // a single profile is not a whole setup
  })
  it('deleting a macro unbinds it everywhere, and app overrides fall back to Global', () => {
    let config: Config = { ...structuredClone(global), macros: { 'user:看板': { steps: [{ delay: 100 }] } },
      base: { cross: 'user:看板', r2: 'none' }, triggers: { 'hold:triangle': 'user:看板' }, returnGuard: 'user:看板' }
    config = writeLayer(config, 'com.x', 'base.r2', 'user:看板')
    expect(macroUses(config, 'user:看板')).toHaveLength(4)
    const next = removeMacro(config, 'user:看板')
    expect(next.macros['user:看板']).toBeUndefined(); expect(macroUses(next, 'user:看板')).toEqual([])
    expect(next.base.cross).toBe('none'); expect(next.triggers).toEqual({}); expect(next.returnGuard).toBeUndefined()
    expect(next.apps!['com.x']).toEqual({})
  })
})

describe('DS Control 自己的 Profile（TSK-PAD-NATIVE 第 2 步）', () => {
  const self = { id: selfApp, defaults: { base: { cross: 'pad_confirm', circle: 'pad_back' } }, baseSlots: [] }
  const global = { base: { cross: 'mouse_left', circle: 'mouse_right', square: 'copy' }, macro: {}, macros: {} } as unknown as Config
  it('进来叠上出厂界面键，出去只留改过的；全没改就不写这份 Profile', () => {
    const shown = withSelf(global, self)
    expect(shown.apps?.[selfApp]).toEqual({ base: { cross: 'pad_confirm', circle: 'pad_back' } })
    expect(withoutSelf(shown, self)).toEqual(global)
    const changed = writeLayer(shown, selfApp, 'base.circle', 'copy')
    expect(withoutSelf(changed, self).apps).toEqual({ [selfApp]: { base: { circle: 'copy' } } })
  })
  it('把键改成和全局一样也要存下来：不写就回到界面键', () => {
    const same = writeLayer(withSelf(global, self), selfApp, 'base.cross', 'mouse_left')
    expect(withoutSelf(same, self).apps).toEqual({ [selfApp]: { base: { cross: 'mouse_left' } } })
    // 「沿用全局」写进全局的动作，而不是删掉
    expect(removeLayer(withSelf(global, self), selfApp, 'base.circle').apps?.[selfApp]).toEqual({ base: { cross: 'pad_confirm', circle: 'mouse_right' } })
  })
  it('老版本没有 selfProfile 时什么都不动', () => {
    expect(withSelf(global, undefined)).toBe(global); expect(withoutSelf(global, undefined)).toBe(global)
  })
})

describe('issue 32: a profile turned off', () => {
  const config = { base: { cross: 'mouse_left' }, apps: { a: { base: { cross: 'copy' } }, [selfApp]: {} } } as unknown as Config
  it('keeps what it holds, and on is not written', () => {
    const off = setProfileOn(config, 'a', false)
    expect(off.apps!.a).toEqual({ base: { cross: 'copy' }, enabled: false })
    expect(profileOff(off, 'a')).toBe(true)
    expect(effective(off, 'a').base.cross).toBe('copy')
    expect(effective(off, 'a')).not.toHaveProperty('enabled')
    expect(setProfileOn(off, 'a', true)).toEqual(config)
    expect(setProfileOn(config, selfApp, false)).toBe(config)
    expect(setProfileOn(config, 'none', false)).toBe(config)
  })
  it('a copy starts on, a moved one stays off, and a file carries it', () => {
    const off = setProfileOn(config, 'a', false)
    expect(copyProfile(off, 'a', 'b').apps!.b).toEqual({ base: { cross: 'copy' } })
    expect(moveProfile(off, 'a', 'b').apps!.b).toEqual({ base: { cross: 'copy' }, enabled: false })
    expect(readProfileFile(profileFile(off, 'a', 'A'))?.layer.enabled).toBe(false)
  })
})

describe('TASTE-504: copying and moving a profile', () => {
  const withChrome = (): Config => ({ ...structuredClone(global), apps: { 'com.chrome': { base: { r2: 'cmd_tab' } } },
    haptics: { bindings: { 'base.cross': { cue: 'tick' } }, appBindings: { 'com.chrome': { 'base.r2': { cue: 'click' } } } },
    triggerEffects: { global: { l2: 'soft' }, apps: { 'com.chrome': { r2: 'hard' } } }, light: { apps: { 'com.chrome': { normal: '#ff0000' } } } } as Config)

  it('a copy has the layer, the feels and the resting effects of the one it came from; the original stays', () => {
    const next = copyProfile(withChrome(), 'com.chrome', 'com.safari') as Config & Record<string, any> & { triggerEffects: any; haptics: any }
    expect(next.apps).toEqual({ 'com.chrome': { base: { r2: 'cmd_tab' } }, 'com.safari': { base: { r2: 'cmd_tab' } } })
    expect(next.haptics.appBindings['com.safari']).toEqual({ 'base.r2': { cue: 'click' } })
    expect(next.triggerEffects.apps['com.safari']).toEqual({ r2: 'hard' })
    expect(next.haptics.bindings).toEqual({ 'base.cross': { cue: 'tick' } })   // Global's own untouched
    next.apps!['com.safari'].base!.r2 = 'none'
    expect(next.apps!['com.chrome'].base!.r2).toBe('cmd_tab')   // not shared
  })
  it('a copy of Global is an empty profile: the app uses Global until something is changed', () => {
    const next = copyProfile(withChrome(), null, 'com.safari') as Config & Record<string, any> & { triggerEffects: any; haptics: any }
    expect(next.apps!['com.safari']).toEqual({})
    expect(next.haptics.appBindings['com.safari']).toBeUndefined()
    expect(next.triggerEffects.apps['com.safari']).toBeUndefined()
  })
  it('moving gives everything to the other app and the first one goes back to Global', () => {
    const next = moveProfile(withChrome(), 'com.chrome', 'com.safari') as Config & Record<string, any> & { triggerEffects: any; haptics: any }
    expect(next.apps).toEqual({ 'com.safari': { base: { r2: 'cmd_tab' } } })
    expect(next.haptics.appBindings).toEqual({ 'com.safari': { 'base.r2': { cue: 'click' } } })
    expect(next.triggerEffects.apps).toEqual({ 'com.safari': { r2: 'hard' } })
    expect(next.triggerEffects.global).toEqual({ l2: 'soft' })
    expect(next.light).toEqual({ apps: { 'com.safari': { normal: '#ff0000' } } })
  })
  it('a profile with no feels or effects of its own moves without leaving empty tables', () => {
    const config = { ...structuredClone(global), apps: { 'com.chrome': { base: { r2: 'cmd_tab' } } } } as Config
    const next = moveProfile(config, 'com.chrome', 'com.safari') as Config & Record<string, unknown>
    expect(next.haptics).toBeUndefined(); expect(next.triggerEffects).toBeUndefined()
    expect(Object.keys(next.apps!)).toEqual(['com.safari'])
  })
})
