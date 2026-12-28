import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { entryInput, entryPath, entrySide, pressSlot, pressSlots, profileEntries } from './profileEntries'
import { selfApp } from './profiles'
import { describeKeys } from '../preview/keyFacts'
import { t } from '../i18n'

// The three app layers of the maintainer's configuration on 2026-11-28 (`dsctl keys --app`), over a small Global.
const config: Config = {
  schemaVersion: 1, macros: {}, parameters: {}, slashText: ' /', atText: ' @',
  base: { l2: 'none', r2: 'none', r3: 'none', square: 'mouse_right', triangle: 'return', create: 'screenshot_area', circle: 'escape', cross: 'mouse_left' },
  macro: { cross: 'paste' },
  triggers: { 'chord:r1+circle': 'user:打开 GitHub 页面' },
  apps: {
    'com.google.Chrome': {
      base: { l2: 'user:上一个标签页', r2: 'user:下一个标签页' },
      triggers: { 'double:circle': 'user:新标签页', 'double:triangle': 'user:关闭标签页', 'hold:triangle': 'user:重开标签页' },
    },
    'com.apple.Preview': {
      base: { create: 'save', l2: 'zoomOut', r2: 'zoomIn', r3: 'reset', square: 'copy' },
      triggers: { 'double:square': 'selectAll' },
    },
    'com.apple.finder': { base: { l2: 'undo', r2: 'selectAll', square: 'copy', triangle: 'paste' } },
  },
}
/** Native's facts for a draft (here its stand-in, pinned to the Swift describer by `keyFacts.test.ts`). */
const layers = (draft: Config, shipped: Record<string, string> = {}) => { const reply = describeKeys(draft, shipped); return reply.valid ? reply.layers : {} }
const line = (app: string) => profileEntries(layers(config)[app]).map(entry => `${entry.key} ${entry.pattern} ${entry.action}${entry.was ? ` (${entry.was})` : ''}`)

describe('PROFILE-VIEW: an app as a manual', () => {
  it('lists each way of pressing, left half, right half, then the bottom; a key’s patterns press first', () => {
    expect(line('com.google.Chrome')).toEqual([
      'l2 press user:上一个标签页',
      'r2 press user:下一个标签页',
      'triangle double user:关闭标签页',
      'triangle hold user:重开标签页',
      'circle double user:新标签页',
    ])
    expect(line('com.apple.Preview')).toEqual([
      'l2 press zoomOut', 'create press save (screenshot_area)', 'r2 press zoomIn', 'square press copy (mouse_right)', 'square double selectAll', 'r3 press reset',
    ])
    expect(line('com.apple.finder')).toEqual(['l2 press undo', 'r2 press selectAll', 'triangle press paste (return)', 'square press copy (mouse_right)'])
  })
  it('an app with no facts has no lines', () => {
    expect(profileEntries(undefined)).toEqual([])
    expect(profileEntries(layers(config)['com.none'])).toEqual([])
  })
  it('says what it replaced only when Global did something there', () => {
    const [l2] = profileEntries(layers(config)['com.apple.finder'])
    expect(l2.was).toBeUndefined()   // Global's L2 is 停用
    expect(profileEntries(layers(config)['com.google.Chrome']).find(entry => entry.path === 'triggers.double:circle')?.was).toBeUndefined()
  })
  it('draws each key where it is on the controller', () => {
    expect(['l3', 'leftStickUp', 'create', 'options', 'triangle', 'r2', 'up', 'touchpad', 'home', 'rightStick', 'rightStickLeft'].map(entryInput))
      .toEqual(['leftStickClick', 'leftStickUp', 'view', 'menu', 'buttonY', 'rightTrigger', 'dpadUp', 'touchpad', 'home', 'rightStickClick', 'rightStickLeft'])
    expect(entryInput('somethingElse')).toBeUndefined()
    expect(entrySide('rightStickDown')).toBe('right')
  })
  it('with every key shown, the rest are Global’s plain presses, marked inherited', () => {
    const all = profileEntries(layers(config)['com.apple.finder'], true)
    expect(all.map(entry => `${entry.path}${entry.inherited ? ' inherited' : ''}`)).toEqual([
      'base.l2', 'base.create inherited', 'base.r2', 'base.triangle', 'base.square', 'base.circle inherited', 'base.cross inherited', 'base.r3 inherited'])
  })
  it('DS Control counts only what differs from its shipped keys, and says the shipped one', () => {
    const shipped = { cross: 'pad_confirm', circle: 'pad_back' }
    const own = { ...config, apps: { [selfApp]: { base: { cross: 'pad_confirm', circle: 'pad_menu' } } } } as Config
    expect(profileEntries(layers(own, shipped)[selfApp])).toEqual([{ path: 'base.circle', key: 'circle', pattern: 'press', action: 'pad_menu', was: 'pad_back', source: 'own' }])
    expect(profileEntries(layers(own, shipped)[selfApp], true).filter(entry => ['cross', 'circle'].includes(entry.key)).map(entry => `${entry.path} ${entry.action}${entry.inherited ? ' inherited' : ''}`))
      .toEqual(['base.circle pad_menu', 'base.cross pad_confirm inherited'])
  })
  it('添加 sets a key pressed once in its base slot and anything else as a combo; a click on the picture is that key', () => {
    const slots = ['cross', 'circle', 'options', 'optionsHold', 'l3', 'r3', 'touchpad', 'touchpadHold', 'leftStick']
    expect(pressSlots(slots)).toEqual(['cross', 'circle', 'options', 'l3', 'r3', 'touchpad'])
    expect(entryPath('tap:cross', slots, ['cross'])).toBe('base.cross')
    expect(entryPath('tap:touchpadQ1', slots, ['cross'])).toBe('triggers.tap:touchpadQ1')
    expect(entryPath('double:circle', slots, ['cross'])).toBe('triggers.double:circle')
    expect(entryPath('hold:options', slots, ['cross'])).toBe('base.optionsHold')
    expect(entryPath('seq:l1>cross', slots, ['cross'])).toBe('macro.cross')
    expect(entryPath('tap:home', slots, ['cross'])).toEqual({ error: t('profile.add.press.error') })
    expect([pressSlot('menu', slots), pressSlot('rightStickClick', slots), pressSlot('touchpad', slots), pressSlot('home', slots)]).toEqual(['options', 'r3', 'touchpad', undefined])
  })
})
