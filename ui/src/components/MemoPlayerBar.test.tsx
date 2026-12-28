// REC-LEVEL (12-08, maintainer: 回放时进度条停了、声音还在、停不下来): the player follows the App's position and the
// note across a rename, and Space pauses from its seek strip.
import { describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen } from '@testing-library/react'
import { MemoPlayerBar } from './MemoPlayerBar'
import { MemosView } from './MemosView'
import type { DSControlModel } from '../hooks/useDSControl'
import type { MemoNote, MemoSummary } from '../contracts'
import { t } from '../i18n'

describe('MemoPlayerBar', () => {
  it('shows where the App is, and Space on the strip pauses, before its bars are read', async () => {
    const playMemo = vi.fn(async () => null)
    const memoShape = vi.fn(async (): Promise<number[] | null> => memoShape.mock.calls.length < 2 ? null : [0.5])
    const model = { playMemo, memoShape } as unknown as DSControlModel
    const { rerender } = render(<MemoPlayerBar model={model} name="a.md" seconds={60} player={{ rate: 1, name: 'a.md', playing: true, position: 10, duration: 60 }} rate={1} />)
    const strip = screen.getByRole('slider', { name: t('player.position.label') })
    expect((strip as HTMLInputElement).value).toBe('10')
    rerender(<MemoPlayerBar model={model} name="a.md" seconds={60} player={{ rate: 1, name: 'a.md', playing: true, position: 12.5, duration: 60 }} rate={1} />)
    expect((strip as HTMLInputElement).value).toBe('12.5')
    strip.focus()
    fireEvent.keyDown(strip, { key: ' ' })
    expect(playMemo).toHaveBeenCalledWith('a.md', 'pause')
    await act(async () => {})
    expect(memoShape.mock.calls).toEqual([['a.md'], ['a.md']])   // asked again until it is there, then no more
  })
})

describe('MemosView follows a note renamed while it is open', () => {
  it('keeps the player when tidying renames the file', async () => {
    const note: MemoNote = { title: '旧', seconds: 60, tags: [], text: '正文', audio: true, modified: 1 }
    let list: MemoSummary[] = [{ name: '旧.md', title: '旧', time: '', seconds: 60, tags: [], text: '', modified: 1, id: 'n1' }]
    const model = new Proxy({
      snapshot: { memo: { folder: '/x', tags: [], recording: null, pending: [], player: { rate: 1, name: '旧.md', playing: true, position: 20, duration: 60 } } },
      listMemos: async () => ({ memos: list, tags: [] }),
      readMemo: async (name: string) => ({ ...note, title: name.replace('.md', '') }),
      memoShape: async () => [],
      playMemo: vi.fn(async () => null),
    } as Record<string, unknown>, { get: (target, key: string) => key in target ? target[key] : async () => null }) as unknown as DSControlModel
    const view = render(<MemosView model={model} />)
    await act(async () => {})
    fireEvent.click(screen.getByText('旧'))
    await act(async () => {})
    expect((screen.getByRole('slider', { name: t('player.position.label') }) as HTMLInputElement).value).toBe('20')
    // Tidying gave it a title: the App renamed the file and its player follows the new name.
    list = [{ ...list[0], name: '新.md', title: '新' }]
    Object.assign((model as unknown as { snapshot: { memo: { player: object } } }).snapshot.memo, { player: { rate: 1, name: '新.md', playing: true, position: 25, duration: 60 } })
    view.rerender(<MemosView model={{ ...model } as DSControlModel} />)
    await act(async () => { window.dispatchEvent(new Event('focus')) })
    await act(async () => {})
    expect((screen.getByRole('slider', { name: t('player.position.label') }) as HTMLInputElement).value).toBe('25')
    expect(screen.getByRole('button', { name: t('player.pause.action') })).toBeTruthy()
  })
})
