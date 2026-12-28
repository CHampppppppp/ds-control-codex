// FILTER: 工坊 › 滤镜 writes the chain through native (`setFilter`), and the change plays the `activate` cue exactly once —
// when native's status brings it back — even though the page has already drawn it.
import { act, renderHook } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { fixture } from '../test/setup'
import { currentChain, setCurrentChain } from './current'
import type { Chain } from './model'

describe('the page writes the chain', () => {
  it('sends the chain as config.json writes it and cues once when the status brings it back', async () => {
    setCurrentChain([])
    const f = fixture()
    const hook = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    const status = (filter: unknown) => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, filter } })
    await act(async () => status([]))
    const cues = () => f.messages.filter(m => m.type === 'padCue')
    expect(cues()).toEqual([])

    const chain: Chain = [{ id: 'real', params: {} }, { id: 'comic', params: { ink: 2 } }]
    // The page draws first (the live preview), then writes.
    act(() => setCurrentChain(chain))
    let done: Promise<boolean>
    act(() => { done = hook.result.current.setFilter(chain) })
    expect(f.messages.at(-1)).toMatchObject({ type: 'setFilter', payload: { chain: [{ id: 'real' }, { id: 'comic', ink: 2 }] } })
    expect(cues()).toEqual([])
    await act(async () => { f.reply(f.messages.length - 1, { chain: [{ id: 'real' }, { id: 'comic', ink: 2 }] }); expect(await done).toBe(true) })
    await act(async () => status([{ id: 'real' }, { id: 'comic', ink: 2 }]))
    await act(async () => status([{ id: 'real' }, { id: 'comic', ink: 2 }]))
    expect(currentChain()).toEqual(chain)
    expect(cues().map(m => m.payload)).toEqual([{ cue: 'activate', pan: 0 }])

    act(() => { done = hook.result.current.setFilter([{ id: 'nope' as never, params: {} }]) })
    await act(async () => { f.reject(f.messages.length - 1, 'INVALID_MESSAGE'); expect(await done).toBe(false) })
    hook.unmount(); f.client.dispose()
    setCurrentChain([])
  })
})
