import { describe, expect, it } from 'vitest'
import { rebase, same } from './rebase'
import type { Config } from '../contracts'

const config = (extra: Record<string, unknown>) => ({ schemaVersion: 1, base: { cross: 'mouse_left' }, macro: {}, macros: {}, parameters: {}, ...extra }) as unknown as Config

describe('PROFILE-VIEW §20: the draft moved onto what was saved, field by field', () => {
  const base = config({ haptics: { feel: 'wood', strength: 1 } })

  it('keeps the draft’s feels when the strength in the same block was saved at once', () => {
    const draft = config({ haptics: { feel: 'wood', strength: 1, bindings: { 'base.cross': { cue: 'click' } } } })
    const saved = config({ haptics: { feel: 'rubber', strength: 0.6 } })
    expect(rebase(base, draft, saved, ['haptics.feel', 'haptics.strength'])?.haptics)
      .toEqual({ feel: 'rubber', strength: 0.6, bindings: { 'base.cross': { cue: 'click' } } })
  })

  it('takes what was saved elsewhere meanwhile, removals included, and keeps what the draft removed', () => {
    const outside = config({ haptics: { feel: 'wood', strength: 1 }, slashText: ' /', apps: { 'com.a': { base: { cross: 'copy' } } } })
    const draft = config({ haptics: { feel: 'wood', strength: 1 }, slashText: ' /', apps: { 'com.a': { base: { cross: 'copy' } } } })
    delete (draft.base as Record<string, unknown>).cross
    const saved = config({ haptics: { feel: 'wood', strength: 1 }, apps: { 'com.a': { base: { cross: 'paste' } } } })
    const next = rebase(outside, draft, saved)!
    expect(next.base).toEqual({})
    expect(next.apps).toEqual({ 'com.a': { base: { cross: 'paste' } } })
    expect('slashText' in next).toBe(false)
  })

  it('refuses when both changed one value outside the command’s own; the command’s own value wins', () => {
    const draft = config({ haptics: { feel: 'metal', strength: 1 }, slashText: 'mine' })
    const saved = config({ haptics: { feel: 'rubber', strength: 1 }, slashText: 'theirs' })
    expect(rebase(config({ ...base, slashText: ' /' }), draft, saved, ['haptics.feel'])).toBeNull()
    expect(rebase(base, config({ haptics: { feel: 'metal', strength: 1 } }), config({ haptics: { feel: 'rubber', strength: 1 } }), ['haptics.feel'])?.haptics)
      .toEqual({ feel: 'rubber', strength: 1 })
  })

  it('treats a list as one value, and compares whatever the key order', () => {
    expect(same({ a: 1, b: [1, { c: 2 }] }, { b: [1, { c: 2 }], a: 1 })).toBe(true)
    expect(same({ a: 1, b: undefined }, { a: 1 })).toBe(true)
    expect(same([1, 2], [2, 1])).toBe(false)
    const listed = (layers: number[]) => config({ haptics: { cues: { knock: { layers } } } })
    expect(rebase(listed([1]), listed([1, 2]), listed([1, 3]))).toBeNull()
  })
})
