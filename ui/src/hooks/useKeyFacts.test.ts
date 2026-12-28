import { act, renderHook } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import type { Config, KeyFactsReply, LayerFacts } from '../contracts'
import type { DSControlModel } from './useDSControl'
import { useKeyFacts } from './useKeyFacts'

const layer = (action: string): Record<string, LayerFacts> => ({ app: { entries: [{ path: 'base.cross', key: 'cross', pattern: 'press', action, source: 'own' }], inherited: [] } })
const draft = (action: string) => ({ schemaVersion: 1, base: { cross: action } }) as unknown as Config
/** PF-01: Global's own changes; native leaves them out of these replies, so they read as none. */
const none: LayerFacts = { entries: [], inherited: [] }
/** A model with a draft, a revision, and native's `describeKeys` answered by hand. */
function rig() {
  const asked: Array<{ config: Config; answer: (reply: KeyFactsReply) => void }> = []
  const describeKeys = vi.fn((config: Config) => new Promise<KeyFactsReply>(resolve => { asked.push({ config, answer: resolve }) }))
  const model = (action: string, counter = 1) => ({ fullDraft: draft(action), envelope: { revision: { sessionID: 's', counter } }, describeKeys }) as unknown as DSControlModel
  return { asked, describeKeys, model }
}
const answered = (reply: KeyFactsReply, answer: (reply: KeyFactsReply) => void) => act(async () => { answer(reply); await Promise.resolve() })

describe('AC-COVER B2: the page asks native about the keys of the draft it shows', () => {
  it('at once on opening and on a new configuration, 400 ms after an edit otherwise', async () => {
    vi.useFakeTimers()
    const r = rig(), hook = renderHook(({ model }) => useKeyFacts(model), { initialProps: { model: r.model('a') } })
    expect(hook.result.current).toBeNull()
    expect(r.asked).toHaveLength(1)
    await answered({ valid: true, layers: layer('a') }, r.asked[0].answer)
    expect(hook.result.current).toEqual({ layers: layer('a'), global: none, stale: false })
    hook.rerender({ model: r.model('b') })
    hook.rerender({ model: r.model('c') })
    act(() => { vi.advanceTimersByTime(399) })
    expect(r.asked).toHaveLength(1)
    act(() => { vi.advanceTimersByTime(1) })
    expect(r.asked.map(item => item.config.base.cross)).toEqual(['a', 'c'])
    hook.rerender({ model: r.model('d', 2) })
    expect(r.asked.map(item => item.config.base.cross)).toEqual(['a', 'c', 'd'])
  })
  it('drops a reply older than one shown, and keeps the last facts, marked stale, for a draft native refuses', async () => {
    vi.useFakeTimers()
    const r = rig(), hook = renderHook(({ model }) => useKeyFacts(model), { initialProps: { model: r.model('a') } })
    hook.rerender({ model: r.model('b', 2) })
    await answered({ valid: true, layers: layer('b') }, r.asked[1].answer)
    await answered({ valid: true, layers: layer('a') }, r.asked[0].answer)
    expect(hook.result.current).toEqual({ layers: layer('b'), global: none, stale: false })
    hook.rerender({ model: r.model('bad', 3) })
    await answered({ valid: false, fields: [{ path: '$.base.cross', message: 'no' }] }, r.asked[2].answer)
    expect(hook.result.current).toEqual({ layers: layer('b'), global: none, stale: true })
    hook.rerender({ model: r.model('e', 4) })
    await answered({ valid: true, layers: layer('e') }, r.asked[3].answer)
    expect(hook.result.current).toEqual({ layers: layer('e'), global: none, stale: false })
  })
})
