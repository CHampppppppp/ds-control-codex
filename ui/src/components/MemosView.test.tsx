// MP-02 (design.md §3.16 #8, maintainer 12-10: 很容易误触): raising an issue is never the default. The repository
// starts empty for every note, 提议题 stays greyed until one is chosen, and the choice is not carried to the next note.
import { describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen } from '@testing-library/react'
import { MemosView } from './MemosView'
import type { DSControlModel } from '../hooks/useDSControl'
import type { IssueAccess, MemoNote, MemoSummary, MemoTidyNote } from '../contracts'
import { t } from '../i18n'

const note: MemoNote = { title: '', seconds: 30, tags: [], text: '正文', audio: false, modified: 1 }
const summary = (name: string, tidy?: MemoTidyNote): MemoSummary => ({ name: `${name}.md`, title: name, time: '', seconds: 30, tags: [], text: '', modified: 1, id: name, tidy })

function setup(list: MemoSummary[], repositories = [{ id: 'one', label: '甲仓库' }, { id: 'two', label: '乙仓库' }], issues?: string[], access: IssueAccess | null = null) {
  const raiseIssue = vi.fn(async () => null)
  // The native side answers the file on disk, or the file as the unsaved edits would be written.
  const memoMarkdown = async (name: string, draft?: { title: string; tags: string[]; text: string }) =>
    `---\ntitle: "${draft?.title ?? name.replace('.md', '')}"\n---\n\n${draft?.text ?? '正文'}\n`
  const model = new Proxy({
    snapshot: { memo: { folder: '/x', tags: [], recording: null, pending: [], repositories } },
    listMemos: async () => ({ memos: list, tags: [] }),
    readMemo: async (name: string) => ({ ...note, title: name.replace('.md', ''), issues }),
    raiseIssue, memoMarkdown, issueAccess: async () => access,
  } as Record<string, unknown>, { get: (target, key: string) => key in target ? target[key] : async () => null }) as unknown as DSControlModel
  render(<MemosView model={model} />)
  return raiseIssue
}
const open = async (title: string) => { fireEvent.click(screen.getByText(title)); await act(async () => {}) }
const raiseButton = () => screen.getByRole('button', { name: t('memo.issue.action') }) as HTMLButtonElement
const picker = () => screen.getByRole('combobox', { name: t('memo.issue.to.label') })

describe('MemosView: 提议题 is never the default (MP-02)', () => {
  it('starts empty, needs a repository chosen, and forgets it on the next note', async () => {
    const raiseIssue = setup([summary('一'), summary('二')])
    await act(async () => {})
    await open('一')
    expect(picker().textContent).toBe(t('memo.issue.to.placeholder'))
    expect(raiseButton().disabled).toBe(true)
    fireEvent.click(raiseButton())
    expect(raiseIssue).not.toHaveBeenCalled()

    // The controller opens the list on its first option even though none is chosen yet (no option is selected).
    fireEvent.click(picker())
    const options = screen.getAllByRole('option')
    expect(options.map(option => option.textContent)).toEqual(['甲仓库', '乙仓库'])
    expect(options.some(option => option.getAttribute('aria-selected') === 'true')).toBe(false)
    expect(document.activeElement).toBe(options[0])
    fireEvent.click(screen.getByRole('option', { name: '乙仓库' }))
    expect(picker().textContent).toBe('乙仓库')
    expect(raiseButton().disabled).toBe(false)
    await act(async () => { fireEvent.click(raiseButton()) })
    expect(raiseIssue).toHaveBeenCalledWith('一.md', 'two')

    await open('二')
    expect(picker().textContent).toBe(t('memo.issue.to.placeholder'))
    expect(raiseButton().disabled).toBe(true)
  })

  it('after a failed tidy, 提原文 is not where the focus or △ lands', async () => {
    setup([summary('三', { state: 'failed', reason: 'exit 1', raise: 'one' })])
    await act(async () => {})
    await open('三')
    const original = screen.getByRole('button', { name: t('memo.tidy.raiseOriginal.action') })
    expect(document.activeElement).not.toBe(original)
    expect(original.hasAttribute('data-pad-primary')).toBe(false)
    expect(original.hasAttribute('autofocus')).toBe(false)
  })
})

describe('MemosView: the issue row (SHAPE-07, design.md §3.17)', () => {
  it('explains GitHub instead of raising on a computer without it (GITHUB-START)', async () => {
    const raiseIssue = setup([summary('一')], [{ id: 'one', label: 'GitHub · a/ds-control' }], undefined, { state: 'missing', kind: 'github', host: 'github.com' })
    await act(async () => {})
    await open('一')
    await act(async () => { fireEvent.click(raiseButton()) })
    expect(raiseIssue).not.toHaveBeenCalled()
    expect(screen.getByText(t('github.about.text'))).toBeTruthy()
  })
  it('says the repositories by their short names, the rest in the list\'s second column', async () => {
    setup([summary('一')], [{ id: 'one', label: 'GitHub · Lunar13737/ds-control-voicecoil' }, { id: 'two', label: 'GitLab · team/tools/notes' }])
    await act(async () => {})
    await open('一')
    fireEvent.click(picker())
    expect(screen.getAllByRole('option').map(option => [option.firstChild?.textContent, option.querySelector('small')?.textContent]))
      .toEqual([['ds-control-voicecoil', 'GitHub · Lunar13737'], ['notes', 'GitLab · team/tools']])
    fireEvent.click(screen.getByRole('option', { name: /notes/ }))
    expect(picker().textContent).toBe('notes')
  })

  it('has no dropdown with one repository: 提议题 raises to it', async () => {
    const raiseIssue = setup([summary('一')], [{ id: 'one', label: 'GitHub · a/ds-control' }])
    await act(async () => {})
    await open('一')
    expect(screen.queryByRole('combobox', { name: t('memo.issue.to.label') })).toBeNull()
    expect(raiseButton().title).toBe(t('memo.issue.toOne.hint', { repository: 'ds-control' }))
    await act(async () => { fireEvent.click(raiseButton()) })
    expect(raiseIssue).toHaveBeenCalledWith('一.md', 'one')
  })

  it('shows the issues raised as marks that open them: the repository once, then 「#号 ↗」', async () => {
    const links = ['https://github.com/a/ds-control/issues/12', 'https://github.com/a/ds-control/issues/128', 'https://gitlab.example.com/g/notes/-/issues/3']
    setup([summary('一')], [{ id: 'one', label: 'GitHub · a/ds-control' }], links)
    await act(async () => {})
    await open('一')
    const row = screen.getByRole('group', { name: t('memo.issue.label') })
    expect([...row.querySelectorAll('.b-inline-name, .b-tag')].map(node => node.textContent)).toEqual([t('memo.issue.label'), 'ds-control', '#12', '#128', 'notes', '#3'])
    expect(screen.getByRole('button', { name: 'ds-control #128' }).title).toBe(t('memo.open.label'))
  })
})

describe('MemosView: 复制 Markdown (MP-02, design.md §3.16 #9)', () => {
  // After a copy the clipboard says 「已复制」 for a moment.
  const copy = async () => {
    fireEvent.click(screen.getAllByRole('button').find(button => [t('memo.copyMarkdown.action'), t('action.copied.status')].includes(button.getAttribute('aria-label') ?? ''))!)
    await act(async () => {})
  }

  it('the detail\'s clipboard copies the whole file, and with unsaved edits the file as it is on screen', async () => {
    const writeText = vi.fn(async (_text: string) => undefined)
    Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText } })
    setup([summary('一'), summary('二')])
    await act(async () => {})
    await open('一')
    await copy()
    expect(writeText).toHaveBeenLastCalledWith('---\ntitle: "一"\n---\n\n正文\n')
    // ST-08: the note is read first; the title is a field once 编辑 is pressed.
    fireEvent.click(screen.getByRole('button', { name: t('memo.edit.action') }))
    fireEvent.change(screen.getByRole('textbox', { name: t('memo.heading.label') }), { target: { value: '改过' } })
    await act(async () => {})
    await copy()
    expect(writeText).toHaveBeenLastCalledWith('---\ntitle: "改过"\n---\n\n正文\n')
    // The list row's Options stay 在访达显示 and 移到废纸篓: copying is the detail's button only (maintainer 12-10).
    screen.getByRole('button', { name: /一/ }).closest('[data-pad-options]')!.dispatchEvent(new CustomEvent('padoptions', { cancelable: true }))
    await act(async () => {})
    expect((await screen.findAllByRole('menuitem')).map(item => item.textContent)).toEqual([t('memo.reveal.action'), t('memo.trash.action')])
  })
})

// MEMO-PATH: nothing in the tab says where the notes are kept; the settings open the folder instead.
describe('MemosView: no file path (MEMO-PATH)', () => {
  it('says no folder in the list or the settings, and opens it with a button', async () => {
    const revealMemoFolder = vi.fn(async () => null)
    const model = new Proxy({
      snapshot: { memo: { folder: '/Users/me/Notes', tags: [], recording: null, pending: [], repositories: [] } },
      listMemos: async () => ({ memos: [summary('一')], tags: [] }), revealMemoFolder,
    } as Record<string, unknown>, { get: (target, key: string) => key in target ? target[key] : async () => null }) as unknown as DSControlModel
    render(<MemosView model={model} />)
    await act(async () => {})
    expect(document.body.innerHTML).not.toContain('/Users/me')
    await open(t('memo.settings.title'))
    expect(document.body.innerHTML).not.toContain('/Users/me')
    fireEvent.click(screen.getByRole('button', { name: t('action.open.action') }))
    expect(revealMemoFolder).toHaveBeenCalledOnce()
  })
})
