// ST-06 · 作用域和差异：一个键在全局或一个 App 里的五种状态（未设、全局有、沿用、覆盖、停用），以及差异清单。
import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { differences, readKey } from './keyScope'
import { selfApp } from './profiles'

const config = {
  schemaVersion: 1, base: { cross: 'mouse_left', circle: 'none', square: 'copy' }, macro: { cross: 'copy' }, macros: {}, parameters: {},
  triggers: { 'hold:cross': 'copy' },
  apps: {
    'com.cut': { base: { cross: 'copy', square: 'none' }, triggers: { 'hold:cross': 'mouse_left' } },
    'com.write': { base: { cross: 'mouse_right' } },
    // DS Control's own profile carries every base key (withSelf): one equal to Global is not a difference.
    [selfApp]: { base: { cross: 'mouse_left', circle: 'pad_back' } },
  },
} as unknown as Config

describe('ST-06 readKey: the five states', () => {
  it('in Global: set or unset, and how many apps differ (DS Control only where it really differs)', () => {
    expect(readKey(config, 'base.cross', null)).toMatchObject({ state: 'set', action: 'mouse_left', apps: 2 })
    expect(readKey(config, 'base.circle', null)).toMatchObject({ state: 'unset', action: 'none', apps: 1 })
    expect(readKey(config, 'base.square', null)).toMatchObject({ state: 'set', apps: 1 })
  })
  it('in an app: own, off (Global does something, the app stops it), inherited, and unset when Global has nothing', () => {
    expect(readKey(config, 'base.cross', 'com.cut')).toMatchObject({ state: 'own', action: 'copy', global: 'mouse_left', own: 'copy' })
    expect(readKey(config, 'base.square', 'com.cut')).toMatchObject({ state: 'off', action: 'none', global: 'copy' })
    expect(readKey(config, 'macro.cross', 'com.cut')).toMatchObject({ state: 'inherited', action: 'copy', global: 'copy' })
    expect(readKey(config, 'macro.cross', 'com.cut').own).toBeUndefined()
    expect(readKey(config, 'base.circle', 'com.cut')).toMatchObject({ state: 'unset', action: 'none' })
  })
  it('reads a trigger whose name has its own punctuation (hold:cross) as one key', () => {
    expect(readKey(config, 'triggers.hold:cross', 'com.cut')).toMatchObject({ state: 'own', action: 'mouse_left', global: 'copy' })
    expect(readKey(config, 'triggers.hold:cross', 'com.write')).toMatchObject({ state: 'inherited', action: 'copy' })
  })
  it('DS Control: a key equal to Global is inherited, a different one is its own', () => {
    expect(readKey(config, 'base.cross', selfApp).state).toBe('inherited')
    expect(readKey(config, 'base.circle', selfApp)).toMatchObject({ state: 'own', action: 'pad_back' })
  })
  it('an app that is not in the config inherits everything', () => {
    expect(readKey(config, 'base.cross', 'com.nowhere')).toMatchObject({ state: 'inherited', action: 'mouse_left' })
  })
})

describe('ST-06 differences', () => {
  const paths = ['base.cross', 'base.circle', 'base.square', 'macro.cross', 'triggers.hold:cross']
  it('in an app: its own and stopped keys, in the order given', () => {
    expect(differences(config, paths, 'com.cut').map(each => [each.path, each.reading.state])).toEqual([
      ['base.cross', 'own'], ['base.square', 'off'], ['triggers.hold:cross', 'own']])
    expect(differences(config, paths, 'com.nowhere')).toEqual([])
  })
  it('in Global: one row per app that differs, not folded together (the range is not lost), apps in the order asked', () => {
    const rows = differences(config, paths, null, apps => [...apps].sort().reverse())
    expect(rows.map(each => `${each.path}|${each.app}`)).toEqual([
      'base.cross|com.write', 'base.cross|com.cut', `base.circle|${selfApp}`, 'base.square|com.cut', 'triggers.hold:cross|com.cut'])
    expect(rows.find(each => each.app === 'com.cut' && each.path === 'base.square')!.reading.state).toBe('off')
  })
})
