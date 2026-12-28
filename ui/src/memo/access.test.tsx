// GITHUB-START: a computer without GitHub gets an explanation and a prompt, never an error; the note is not held up.
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { IssueAccess } from '../contracts'
import { t } from '../i18n'
import { PanelForm, type PanelFormMessage } from './PanelForm'
import { useIssueAccess } from './access'

afterEach(() => { vi.unstubAllGlobals() })

function Page({ ask, go }: { ask: () => Promise<IssueAccess | null>; go: () => void }) {
  const access = useIssueAccess(ask)
  return <><button onClick={() => void access.check('x').then(ok => { if (ok) go() })}>press</button>{access.help}</>
}
const press = (name: string) => act(async () => { fireEvent.click(screen.getByRole('button', { name })) })

describe('raising a note without GitHub', () => {
  it('goes on when it is ready or cannot be found out', async () => {
    for (const answer of [{ state: 'ready' }, { state: 'failed' }, null] as const) {
      const go = vi.fn(), page = render(<Page ask={async () => answer} go={go} />)
      await press('press')
      expect(go).toHaveBeenCalledTimes(1); expect(screen.queryByRole('dialog')).toBeNull()
      page.unmount()
    }
  })
  it('explains it and copies the whole prompt when it is missing', async () => {
    const writeText = vi.fn(async (_: string) => undefined), go = vi.fn()
    vi.stubGlobal('navigator', Object.assign(Object.create(navigator), { clipboard: { writeText } }))
    render(<Page ask={async () => ({ state: 'missing', kind: 'github', host: 'github.com' })} go={go} />)
    await press('press')
    expect(screen.getByText(t('github.about.text'))).toBeTruthy()
    await press(t('github.copy.action'))
    expect(writeText).toHaveBeenCalledWith(t('github.prompt.text'))
    await press(t('action.done.action'))
    expect(screen.queryByText(t('github.about.text'))).toBeNull(); expect(go).not.toHaveBeenCalled()
  })
  it('puts the note panel back on only keeping the note', async () => {
    const post = vi.fn(async (message: PanelFormMessage) => message.type === 'issueAccess' ? { state: 'signedOut', kind: 'github', host: 'github.com' } : null)
    render(<PanelForm review={{ stamp: '10:00', seconds: 5, title: '题', text: '', known: [], tags: [], repositories: [{ id: 'gh:ds', label: 'GitHub · a/ds' }], target: '' }}
      text="" onText={() => undefined} addFiles={async () => null} post={post} />)
    fireEvent.click(screen.getByRole('combobox', { name: t('memo.destination.label') }))
    await act(async () => { fireEvent.click(screen.getByRole('option', { name: /ds/ })) })
    await waitFor(() => expect(post).toHaveBeenLastCalledWith(expect.objectContaining({ type: 'form', target: '' })))
    expect(screen.getByText(t('github.about.text'))).toBeTruthy()
  })
})
