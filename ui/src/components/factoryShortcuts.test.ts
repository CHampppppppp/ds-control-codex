import { describe, expect, it } from 'vitest'
import type { DSControlModel } from '../hooks/useDSControl'
import { factoryHelp, isFactory, isFactoryGesture } from './CombosPanel'
import { t } from '../i18n'

// FACTORY: a combo still on its factory action is marked 出厂默认; the person's own action on it is not.
const model = (triggers: Record<string, string>) => ({
  fullDraft: { schemaVersion: 1, base: {}, macro: { triangle: 'handoff' }, macros: {}, triggers },
  envelope: { catalog: { actions: [{ id: 'keyboard_toggle', label: '虚拟键盘' }, { id: 'handoff', label: '多机切换' }, { id: 'system_webHints', label: '直达点击' }, { id: 'copy', label: '复制' }],
    factoryShortcuts: { 'hold:l3+r3': 'keyboard_toggle', 'seq:l1>triangle': 'handoff', 'double:r1': 'memo_record', 'double:l1': 'system_webHints' } } },
}) as unknown as DSControlModel

describe('factory shortcuts', () => {
  it('marks only a combo still on its factory action', () => {
    const m = model({ 'hold:l3+r3': 'keyboard_toggle', 'double:r1': 'copy', 'chord:l1+r1': 'copy' })
    expect(isFactory(m, 'triggers.hold:l3+r3')).toBe(true)
    expect(isFactory(m, 'macro.triangle')).toBe(true)
    expect(isFactory(m, 'triggers.double:r1')).toBe(false)
    expect(isFactory(m, 'triggers.chord:l1+r1')).toBe(false)
  })
  it('marks L1 twice → 直达点击 in 系统手势 (a system gesture, never a trigger)', () => {
    const m = model({})
    expect(isFactoryGesture(m, 'double:l1', 'system_webHints')).toBe(true)
    expect(isFactoryGesture(m, 'hold:l1+r1@1.0', 'system_webHints')).toBe(false)
    expect(isFactory(m, 'triggers.double:l1')).toBe(false)
  })
  it('lists every factory shortcut in its help layer', () => {
    const help = factoryHelp(model({}))
    expect(help.title).toBe(t('combos.factory.title'))
    expect(help.paragraphs).toHaveLength(5)
  })
})
