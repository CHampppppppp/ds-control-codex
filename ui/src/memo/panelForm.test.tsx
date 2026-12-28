// FIX-PANEL-FORM (12-08): what the native panel now hands the page beyond M2's walk — a note saved but raised later
// (`held`, only 完成), and a repository added from the form joining the 去向 list under its own name.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { PanelForm, PanelIssueResult, PanelSound, type PanelFormMessage } from './PanelForm'
import { t } from '../i18n'

describe('随手记面板的表单 (FIX-PANEL-FORM)', () => {
  it('shows a held note with the panel\'s line and lets it be finished', () => {
    const posted: PanelFormMessage[] = []
    render(<PanelIssueResult issue={{ state: 'held', label: 'ds-control', notice: '存好了，整理完再提' }} post={message => { posted.push(message); return Promise.resolve(null) }} />)
    expect(screen.getByText('存好了，整理完再提')).toBeTruthy()
    const done = screen.getByRole('button', { name: t('action.done.action') }) as HTMLButtonElement
    expect(done.disabled).toBe(false)
    expect(screen.queryByRole('button', { name: t('action.retry.action') })).toBeNull()
    fireEvent.click(done)
    expect(posted).toEqual([{ type: 'done' }])
  })

  it('puts a repository added here into the list and chooses it', async () => {
    const posted: PanelFormMessage[] = []
    const post = (message: PanelFormMessage) => { posted.push(message); return Promise.resolve(message.type === 'addRepository' ? { id: 'gh:new', label: 'new-repo' } : null) }
    render(<PanelForm review={{ stamp: '10:00', seconds: 5, title: '题', text: '', known: [], tags: [], repositories: [], target: '' }}
      text="" onText={() => undefined} addFiles={() => Promise.resolve(null)} post={post} />)
    fireEvent.click(screen.getByRole('combobox', { name: t('memo.destination.label') }))
    fireEvent.click(screen.getByRole('option', { name: t('memo.destination.new.name') }))
    fireEvent.change(screen.getByLabelText(t('memo.repository.url.label')), { target: { value: 'https://github.com/a/new-repo' } })
    await act(async () => { fireEvent.click(screen.getByRole('button', { name: t('action.add.action') })) })
    expect(posted.at(-1)).toEqual({ type: 'form', title: '题', tags: [], target: 'gh:new' })
    expect(screen.getByRole('combobox', { name: t('memo.destination.label') }).textContent).toBe('new-repo')
  })

  it('always opens on 「只存随手记」, whatever the panel remembers (design.md §3.16.8)', () => {
    render(<PanelForm review={{ stamp: '10:00', seconds: 5, title: '题', text: '', known: [], tags: [], repositories: [{ id: 'gh:ds', label: 'ds-control' }], target: 'gh:ds' }}
      text="" onText={() => undefined} addFiles={() => Promise.resolve(null)} post={() => Promise.resolve(null)} />)
    expect(screen.getByRole('combobox', { name: t('memo.destination.label') }).textContent).toBe(t('memo.destination.memo.name'))
  })

  it('plays the recording from the sound card: play, the playhead from the panel, seek, pause (MP-01)', async () => {
    const posted: PanelFormMessage[] = []
    let at = 0, playing = false
    const post = (message: PanelFormMessage) => {
      posted.push(message)
      if (message.type === 'seek') at = message.at
      if (message.type === 'play' || message.type === 'pause') playing = message.type === 'play'
      return Promise.resolve({ playing, position: at, duration: 100 })
    }
    render(<PanelSound peaks={[0.2, 0.8, 0.5]} seconds={100} stamp="12月10日 14:03" post={post} />)
    expect(screen.getByText('12月10日 14:03')).toBeTruthy()
    await act(async () => { fireEvent.click(screen.getByRole('button', { name: t('player.play.action') })) })
    expect(posted.at(-1)).toEqual({ type: 'play' })
    expect(screen.getByRole('button', { name: t('player.pause.action') })).toBeTruthy()
    await act(async () => { fireEvent.change(screen.getByRole('slider', { name: t('player.position.label') }), { target: { value: '30' } }) })
    expect(posted.at(-1)).toEqual({ type: 'seek', at: 30 })
    await act(async () => { fireEvent.click(screen.getByRole('button', { name: t('player.pause.action') })) })
    expect(posted.at(-1)).toEqual({ type: 'pause' })
    expect(screen.getByRole('button', { name: t('player.play.action') })).toBeTruthy()
  })
})
