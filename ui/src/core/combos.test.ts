import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { t } from '../i18n'
import { comboLabel, comboLists, comboPath, gestureSentence, moveCombo, restoreCombo, trashCombo } from './combos'
// AC-CLI: the cases the Swift sentences (`Sources/DSConfig/DescribeGesture.swift`) run too.
import shared from '../../../Tests/Fixtures/gesture-sentences.json'

const slots = ['cross', 'up']
const config = (extra: Partial<Config> = {}) => ({ schemaVersion: 1, base: {}, macro: { cross: 'copy' }, macros: {}, parameters: {}, ...extra }) as unknown as Config

describe('combos', () => {
  it('stores each input where the engine reads it', () => {
    expect(comboPath('seq:l1>cross', slots)).toBe('macro.cross')
    expect(comboPath('hold:options', slots)).toBe('base.optionsHold')
    expect(comboPath('seq:l1+l2>up,up', slots)).toBe('triggers.seq:l1+l2>up,up')
    expect(comboPath('tap:cross', slots)).toEqual({ error: t('combo.tap.error') })
    expect(comboLabel('seq:l1+l2>up,leftStickDown')).toBe('按住 L1+L2，再按 ↑ 左摇杆↓')
  })

  it('trashes a combo with its app actions, restores it, and keeps built-ins recoverable', () => {
    const defaults = config({ triggers: { 'seq:l1+l2>up': 'paste' } })
    const start = config({ triggers: { 'seq:l1+l2>up': 'paste', 'hold:cross': 'cut' }, apps: { 'com.x': { triggers: { 'hold:cross': 'none' } } } })
    const deleted = trashCombo(trashCombo(start, defaults, 'triggers.hold:cross'), defaults, 'macro.cross')
    expect(deleted.trash).toEqual({ 'hold:cross': { action: 'cut', apps: { 'com.x': 'none' } }, 'seq:l1>cross': { action: 'copy' } })
    expect(deleted.triggers).toEqual({ 'seq:l1+l2>up': 'paste' })
    expect(deleted.macro.cross).toBe('none')
    expect(comboLists(deleted, defaults, slots).trash).toEqual(['hold:cross', 'seq:l1>cross'])

    const back = restoreCombo(deleted, defaults, 'hold:cross', slots)
    expect(back.triggers?.['hold:cross']).toBe('cut'); expect(back.apps?.['com.x'].triggers?.['hold:cross']).toBe('none')
    // A built-in switched off with nothing kept comes back with its default action.
    const off = trashCombo(start, defaults, 'triggers.seq:l1+l2>up')
    expect(restoreCombo({ ...off, trash: undefined }, defaults, 'seq:l1+l2>up', slots).triggers?.['seq:l1+l2>up']).toBe('paste')
  })

  it('re-records an input by moving its actions', () => {
    const moved = moveCombo(config({ triggers: { 'hold:cross': 'cut' } }), 'triggers.hold:cross', 'triggers.double:cross')
    expect(moved.triggers).toEqual({ 'double:cross': 'cut' })
  })
})

describe('gesture sentences shared with dsctl describe', () => {
  it.each(shared.cases)('$key', ({ key, sentence, label }) => {
    expect(gestureSentence(key)).toBe(sentence)
    expect(comboLabel(key)).toBe(label)
  })
})
