import { describe, expect, it } from 'vitest'
import { countChanges } from './changes'

describe('countChanges (TASTE-207)', () => {
  it('counts differing leaves and whole lists, not stamps', () => {
    const a = { parameters: { speed: 1, accel: 2 }, macros: { x: { keyCodes: [1, 2] } }, editedAt: { a: 1 } }
    expect(countChanges(a, structuredClone(a))).toBe(0)
    expect(countChanges(a, { ...a, parameters: { speed: 3, accel: 2 }, editedAt: { a: 2 } })).toBe(1)
    expect(countChanges(a, { ...a, parameters: { speed: 3, accel: 4 }, macros: { x: { keyCodes: [2, 1] } } })).toBe(3)
  })
  it('an added or removed block counts its leaves, at least one', () => {
    expect(countChanges({}, { apps: { safari: { a: 1, b: 2 } } })).toBe(2)
    expect(countChanges({ apps: { safari: {} } }, {})).toBe(1)
  })
})
