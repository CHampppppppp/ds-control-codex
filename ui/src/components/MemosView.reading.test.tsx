// ST-08 (STAGE §4.3, 纸面阅读): reading and editing one note with one player. The note is read by default; the editor comes
// when asked for; 「原文」 is the note's version 1 and switching to it leaves the player alone; unsaved edits, a change on
// disk and every failure stay in sight. Issues go to a test double (`raiseIssue` is a mock): nothing is sent.
import { describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { MemosView } from './MemosView'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Memo, MemoNote, MemoOriginal, MemoSummary } from '../contracts'
import { t } from '../i18n'
import { tidyReason } from './MemoTidySettings'

const long = ['# 第一节', '', ...Array.from({ length: 60 }, (_, i) => `- 第 ${i + 1} 条：${'很长的一句话'.repeat(8)}`), '', '## 第二节', '', '```', 'code', '```'].join('\n')

interface World { notes: Record<string, MemoNote>; list: MemoSummary[]; originals: Record<string, MemoOriginal | null>; memo: Memo; confirm: boolean }
function setup(world: Partial<World> = {}) {
  const w: World = {
    notes: { 'a.md': { title: '有录音', seconds: 75, tags: ['技术'], text: '整理过的**正文**', audio: true, modified: 1000 },
      'b.md': { title: '没录音', seconds: 0, tags: [], text: '只有文字', audio: false, modified: 1000 } },
    list: [], originals: { 'a.md': { title: '有录音', text: '嗯 原来的 口述', tags: ['技术'], saved: Date.UTC(2026, 10, 16) } },
    memo: { folder: '/x', tags: [], recording: null, pending: [], repositories: [{ id: 'one', kind: 'github', host: 'github.com', path: 'a/b', label: 'GitHub · a/b' }], player: { rate: 1, name: 'a.md', playing: true, position: 20, duration: 75 } },
    confirm: true, ...world,
  }
  if (!w.list.length) w.list = Object.entries(w.notes).map(([name, note]) => ({ name, title: note.title, time: '', seconds: note.seconds, tags: note.tags, text: note.text, modified: note.modified, id: name === 'a.md' ? 'n-a' : null, tidy: name === 'a.md' ? { state: 'tidied', reason: null, raise: null } : null }))
  const calls = {
    playMemo: vi.fn(async () => null), raiseIssue: vi.fn(async () => null), confirmDiscard: vi.fn(async () => w.confirm),
    readMemo: vi.fn(async (name: string) => ({ ...w.notes[name] })), saveMemo: vi.fn(async (name: string) => ({ name, modified: w.notes[name].modified })),
    restoreMemoOriginal: vi.fn(async (name: string) => ({ name, modified: 2000 })), retranscribeMemo: vi.fn(async () => ({})),
  }
  const target: Record<string, unknown> = {
    snapshot: { memo: w.memo },
    listMemos: async () => ({ memos: w.list.map(item => ({ ...item })), tags: ['技术'] }),
    memoOriginal: async (name: string) => w.originals[name] ?? null,
    ...calls,
  }
  const make = () => new Proxy(target, { get: (object, key: string) => key in object ? object[key] : async () => null }) as unknown as DSControlModel
  const view = render(<MemosView model={make()} />)
  /** Native pushed a new status: the page gets a new model with it. */
  const push = async (memo: Partial<Memo>) => { w.memo = { ...w.memo, ...memo }; target.snapshot = { memo: w.memo }; view.rerender(<MemosView model={make()} />); await act(async () => {}) }
  return { w, calls, push }
}
const settle = () => act(async () => {})
const open = async (title: string) => { fireEvent.click(screen.getByText(title)); await settle(); await settle() }
const button = (name: string) => screen.getByRole('button', { name }) as HTMLButtonElement
const slider = () => screen.getByRole('slider', { name: t('player.position.label') }) as HTMLInputElement
const focusBack = async () => { await act(async () => { window.dispatchEvent(new Event('focus')) }); await settle() }

describe('ST-08 reading', () => {
  it('reads a note by default: its title, the text as Markdown, and the player pinned under the pane', async () => {
    setup()
    await settle()
    await open('有录音')
    expect(screen.getByRole('heading', { name: '有录音' })).toBeTruthy()
    expect(screen.queryByRole('textbox', { name: t('memo.heading.label') })).toBeNull()
    expect(screen.getByRole('document', { name: t('memo.body.label') }).querySelector('strong')?.textContent).toBe('正文')
    // The player is the list-detail's pinned foot, not part of the text.
    expect(slider().closest('.b-list-detail-foot')).not.toBeNull()
    expect(slider().value).toBe('20')
    expect(document.querySelector('[data-prototype="reading"]')).not.toBeNull()
  })

  it('has no player for a note without a recording, says so, and cannot transcribe it again', async () => {
    setup()
    await settle()
    await open('没录音')
    expect(screen.queryByRole('group', { name: t('player.label') })).toBeNull()
    expect(document.querySelector('.b-list-detail-foot')).toBeNull()
    expect(screen.getByText(new RegExp(t('memo.audio.missing.status')))).toBeTruthy()
    expect(button(t('memo.retranscribe.action')).disabled).toBe(true)
    // No version 1 (no id): nothing to switch to.
    expect(screen.queryByRole('radiogroup', { name: t('memo.version.label') })).toBeNull()
  })

  it('renders a long Markdown note whole, headings and lists and code', async () => {
    setup({ notes: { 'a.md': { title: '长', seconds: 10, tags: [], text: long, audio: true, modified: 1 } }, originals: {} })
    await settle()
    await open('长')
    const body = screen.getByRole('document', { name: t('memo.body.label') })
    expect(body.querySelectorAll('li')).toHaveLength(60)
    expect([...body.querySelectorAll('h1, h2')].map(node => node.textContent)).toEqual(['第一节', '第二节'])
    expect(body.querySelector('pre code')?.textContent).toBe('code\n')
  })
})

describe('ST-08 原文 and 整理稿', () => {
  it('switches to the original and back without touching the player: same strip, same position, no command sent', async () => {
    const { calls } = setup()
    await settle()
    await open('有录音')
    const strip = slider()
    const versions = screen.getByRole('radiogroup', { name: t('memo.version.label') })
    expect(within(versions).getAllByRole('radio').map(node => node.textContent)).toEqual([t('memo.version.tidied.name'), t('memo.original.title')])
    fireEvent.click(within(versions).getByRole('radio', { name: t('memo.original.title') }))
    expect(screen.getByLabelText(t('memo.original.title')).textContent).toBe('嗯 原来的 口述')
    expect(screen.queryByRole('document', { name: t('memo.body.label') })).toBeNull()
    expect(slider()).toBe(strip)
    expect(slider().value).toBe('20')
    fireEvent.click(within(versions).getByRole('radio', { name: t('memo.version.tidied.name') }))
    expect(slider()).toBe(strip)
    expect(calls.playMemo).not.toHaveBeenCalled()
    // No time marks are made up: neither text carries per-sentence times or seek links.
    expect(document.querySelector('.memo-note [data-time], .memo-note a[href^="#t"]')).toBeNull()
  })

  it('restores the original after asking, and reads the note back', async () => {
    const { w, calls } = setup()
    await settle()
    await open('有录音')
    fireEvent.click(within(screen.getByRole('radiogroup', { name: t('memo.version.label') })).getByRole('radio', { name: t('memo.original.title') }))
    w.notes['a.md'] = { ...w.notes['a.md'], text: '嗯 原来的 口述', modified: 2000 }
    fireEvent.click(button(t('memo.original.restore.action')))
    await settle(); await settle()
    expect(calls.confirmDiscard).toHaveBeenCalledWith(t('memo.original.restore.question'))
    expect(calls.restoreMemoOriginal).toHaveBeenCalledWith('a.md', 1000)
    expect(screen.getByText(t('memo.original.restored.status'))).toBeTruthy()
    expect(screen.getByRole('document', { name: t('memo.body.label') }).textContent).toContain('嗯 原来的 口述')
  })
})

describe('ST-08 editing', () => {
  it('opens the editor on demand, shows unsaved edits, and saves them', async () => {
    const { calls } = setup()
    await settle()
    await open('有录音')
    const strip = slider()
    fireEvent.click(button(t('memo.edit.action')))
    expect(slider()).toBe(strip)
    fireEvent.change(screen.getByRole('textbox', { name: t('memo.heading.label') }), { target: { value: '新标题' } })
    await settle()
    // Pinned under the pane with the player: never scrolled away.
    expect(screen.getByText(t('memo.unsaved.status')).closest('.b-list-detail-foot')).not.toBeNull()
    // Raising waits for the save (the test double is never called).
    expect(button(t('memo.issue.action')).disabled).toBe(true)
    fireEvent.click(button(t('action.save.action')))
    await settle()
    expect(calls.saveMemo).toHaveBeenCalledWith('a.md', '新标题', ['技术'], '整理过的**正文**', 1000)
    expect(screen.queryByText(t('memo.unsaved.status'))).toBeNull()
    expect(calls.raiseIssue).not.toHaveBeenCalled()
  })

  it('asks before leaving unsaved edits for another note, and keeps them when told no', async () => {
    const { w, calls } = setup({ confirm: false })
    await settle()
    await open('有录音')
    fireEvent.click(button(t('memo.edit.action')))
    fireEvent.change(screen.getByRole('textbox', { name: t('memo.heading.label') }), { target: { value: '改了' } })
    await settle()
    await open('没录音')
    expect(calls.confirmDiscard).toHaveBeenCalledWith(t('memo.discard.question', { title: '改了' }))
    expect((screen.getByRole('textbox', { name: t('memo.heading.label') }) as HTMLInputElement).value).toBe('改了')
    w.confirm = true
    await open('没录音')
    expect(screen.getByRole('heading', { name: '没录音' })).toBeTruthy()
    expect(screen.queryByText(t('memo.unsaved.status'))).toBeNull()
  })

  it('leaving the editor with edits asks, then shows what is saved', async () => {
    const { calls } = setup()
    await settle()
    await open('有录音')
    fireEvent.click(button(t('memo.edit.action')))
    fireEvent.change(screen.getByRole('textbox', { name: t('memo.heading.label') }), { target: { value: '改了' } })
    await settle()
    fireEvent.click(button(t('memo.read.action')))
    await settle()
    expect(calls.confirmDiscard).toHaveBeenCalled()
    expect(screen.getByRole('heading', { name: '有录音' })).toBeTruthy()
  })
})

describe('ST-08 changes from outside and failures', () => {
  it('reads a note changed on disk again when it has no edits', async () => {
    const { w, calls } = setup()
    await settle()
    await open('有录音')
    w.notes['a.md'] = { ...w.notes['a.md'], text: '别处改的', modified: 5000 }
    w.list = w.list.map(item => item.name === 'a.md' ? { ...item, modified: 5000 } : item)
    await focusBack()
    expect(calls.readMemo).toHaveBeenCalledTimes(2)
    expect(screen.getByRole('document', { name: t('memo.body.label') }).textContent?.trim()).toBe('别处改的')
    expect(screen.getByText(t('memo.external.status'))).toBeTruthy()
  })

  it('keeps unsaved edits when the file changed on disk, says saving would fail, and can read it again', async () => {
    const { w } = setup()
    await settle()
    await open('有录音')
    fireEvent.click(button(t('memo.edit.action')))
    fireEvent.change(screen.getByRole('textbox', { name: t('memo.heading.label') }), { target: { value: '我改的' } })
    await settle()
    w.notes['a.md'] = { ...w.notes['a.md'], title: '别处改的', modified: 5000 }
    w.list = w.list.map(item => item.name === 'a.md' ? { ...item, modified: 5000 } : item)
    await focusBack()
    expect((screen.getByRole('textbox', { name: t('memo.heading.label') }) as HTMLInputElement).value).toBe('我改的')
    expect(screen.getByText(t('memo.external.dirty.status')).closest('.b-list-detail-foot')).not.toBeNull()
    fireEvent.click(button(t('memo.external.reload.action')))
    await settle()
    expect((screen.getByRole('textbox', { name: t('memo.heading.label') }) as HTMLInputElement).value).toBe('别处改的')
    expect(screen.queryByText(t('memo.external.dirty.status'))).toBeNull()
  })

  it('a failed transcription says why and leaves the text alone', async () => {
    const { push } = setup()
    await settle()
    await open('有录音')
    fireEvent.click(button(t('memo.retranscribe.action')))
    await settle()
    await push({ retranscribed: { name: 'a.md', text: null, error: '没有网络' } })
    expect(screen.getByText(t('memo.retranscribe.error', { reason: '没有网络' }))).toBeTruthy()
    expect(screen.getByRole('document', { name: t('memo.body.label') }).textContent?.trim()).toBe('整理过的正文')
  })

  it('a finished transcription opens the editor with the new text, unsaved', async () => {
    const { push } = setup()
    await settle()
    await open('有录音')
    await push({ retranscribed: { name: 'a.md', text: '新转写', error: null, engine: '苹果识别' } })
    expect((screen.getByRole('textbox', { name: t('memo.body.label') }) as HTMLTextAreaElement).value).toBe('新转写')
    expect(screen.getByText(t('memo.unsaved.status'))).toBeTruthy()
  })

  it('a failed tidy that waits to raise shows the reason and both ways on, without raising', async () => {
    const { w, calls } = setup()
    w.list = w.list.map(item => item.name === 'a.md' ? { ...item, tidy: { state: 'failed', reason: 'exit 1', raise: 'one' } } : item)
    await focusBack()
    await open('有录音')
    expect(screen.getByRole('alert').textContent).toBe(t('memo.tidy.failedRaise.status', { reason: tidyReason('exit 1') }))
    expect(button(t('memo.tidy.raiseOriginal.action'))).toBeTruthy()
    expect(button(t('memo.tidy.notNow.action'))).toBeTruthy()
    // Not tidied: the text is 「当前稿」, not 「整理稿」.
    expect(within(screen.getByRole('radiogroup', { name: t('memo.version.label') })).getAllByRole('radio')[0].textContent).toBe(t('memo.version.now.name'))
    expect(calls.raiseIssue).not.toHaveBeenCalled()
  })
})
