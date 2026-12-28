import { describe, expect, it } from 'vitest'
import { applyBindingSelection, decodeTextAction, encodeTextAction, selectionFromAction } from './bindings'
import { previewDefaults } from './preview/data'

describe('mapping action bindings', () => {
  it('keeps a global chord and an app hold independent', () => {
    const config = structuredClone(previewDefaults)
    const global = applyBindingSelection(config, 'base.cross', null,
      { category: 'keyboard', action: 'binding', mode: 'tap', keyCodes: [55, 8], text: '' })
    const app = applyBindingSelection(global, 'base.cross', 'com.apple.Safari',
      { category: 'keyboard', action: 'binding', mode: 'hold', keyCodes: [49], text: '' })
    expect(app.base.cross).toBe('binding:1')
    expect(app.apps?.['com.apple.Safari']?.base?.cross).toBe('binding:2')
    expect(app.macros['binding:1']).toEqual({ keyCodes: [55, 8], mode: 'tap' })
    expect(app.macros['binding:2']).toEqual({ keyCodes: [49], mode: 'hold' })
    expect(selectionFromAction(app.base.cross, app).keyCodes).toEqual([55, 8])
    expect(selectionFromAction(app.apps!['com.apple.Safari']!.base!.cross, app).mode).toBe('hold')
  })

  it('changes a Global held-for-a-time combo in place: its key has a dot of its own', () => {
    const config = structuredClone(previewDefaults)
    config.triggers = { ...config.triggers, 'hold:cross+circle@1.0': 'none' }
    const next = applyBindingSelection(config, 'triggers.hold:cross+circle@1.0', null, { category: 'builtin', action: 'copy', mode: 'tap', keyCodes: [], text: '' })
    expect(next.triggers?.['hold:cross+circle@1.0']).toBe('copy')
    expect(next.triggers?.['hold:cross+circle@1']).toBeUndefined()
  })

  it('releases an app\'s private plan when it changes category or goes back to Global', () => {
    const first = applyBindingSelection(structuredClone(previewDefaults), 'triggers.hold:cross', 'com.apple.Safari',
      { category: 'keyboard', action: 'binding', mode: 'tap', keyCodes: [55, 9], text: '' })
    const changed = applyBindingSelection(first, 'triggers.hold:cross', 'com.apple.Safari',
      { category: 'mouse', action: 'mouse_left', mode: 'tap', keyCodes: [], text: '' })
    expect(changed.apps?.['com.apple.Safari']?.triggers?.['hold:cross']).toBe('mouse_left')
    expect(changed.macros['binding:1']).toBeUndefined()
    const back = applyBindingSelection(first, 'triggers.hold:cross', 'com.apple.Safari', null)
    expect(back.apps?.['com.apple.Safari']).toEqual({})
    expect(back.macros['binding:1']).toBeUndefined()
  })

  it('stores nothing for an app that picks what Global already does', () => {
    const same = applyBindingSelection(structuredClone(previewDefaults), 'base.cross', 'com.apple.Safari',
      { category: 'mouse', action: previewDefaults.base.cross, mode: 'tap', keyCodes: [], text: '' })
    expect(same.apps?.['com.apple.Safari']?.base?.cross).toBeUndefined()
  })

  it('encodes Unicode text without exposing it in action identifiers and decodes it', () => {
    const encoded = encodeTextAction('你好，Mac')
    expect(encoded).toMatch(/^text:[A-Za-z0-9_-]+$/)
    expect(decodeTextAction(encoded)).toBe('你好，Mac')
    expect(selectionFromAction(encoded, previewDefaults)).toMatchObject({ category: 'builtin', action: 'custom_text', text: '你好，Mac' })
  })

  it('preserves a legacy user macro whose name starts with _bind_', () => {
    const config = structuredClone(previewDefaults)
    config.macros['user:_bind_notes'] = { keyCodes: [55, 8], mode: 'tap' }
    config.base.cross = 'user:_bind_notes'
    const changed = applyBindingSelection(config, 'base.cross', null,
      { category: 'mouse', action: 'mouse_left', mode: 'tap', keyCodes: [], text: '' })
    expect(changed.macros['user:_bind_notes']).toEqual({ keyCodes: [55, 8], mode: 'tap' })
  })

  it('reports the private binding limit without changing the configuration', () => {
    const config = structuredClone(previewDefaults)
    for (let number = 1; number <= 256; number++) config.macros[`binding:${number}`] = { keyCodes: [49], mode: 'tap' }
    expect(() => applyBindingSelection(config, 'base.cross', null,
      { category: 'keyboard', action: 'binding', mode: 'tap', keyCodes: [55, 8], text: '' }))
      .toThrow('按键绑定已达到上限')
    expect(config.base.cross).toBe(previewDefaults.base.cross)
  })
})
