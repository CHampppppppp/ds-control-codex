// Design VOICE R8: the GitLab / GitHub repositories notes can be raised to. Paste a repository's link; issues go through
// the gh / glab sign-in already on this Mac, which DS Control never reads or keeps.
import { useState } from 'react'
import type { MemoRepository } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { AddButton, Button, Card, DeleteButton, Hint, Inline, Notice, Row, Rows, Switch, TextField } from '../blocks'
import { t } from '../i18n'
import { useIssueAccess } from '../memo/access'
import { MemoTidySettings } from './MemoTidySettings'
import './memo.css'

/** Adding a repository by its link; used in settings and in the review window. `onSaved` gets its id. */
export function RepositoryForm({ model, onSaved, onCancel }: { model: DSControlModel; onSaved?: (id: string) => void; onCancel?: () => void }) {
  const [link, setLink] = useState('')
  const [busy, setBusy] = useState(false)
  const access = useIssueAccess(model.issueAccess)
  const add = async () => {
    setBusy(true)
    if (!await access.check(link.trim())) { setBusy(false); return }
    const id = await model.addMemoRepository(link.trim())
    setBusy(false)
    if (id) { setLink(''); onSaved?.(id) }
  }
  return <Inline label={t('memo.repository.add.title')}>
    <TextField live className="memo-grow" label={t('memo.repository.link.label')} placeholder={t('memo.repository.link.example')} value={link} onCommit={setLink} onEnter={() => { if (link.trim()) void add() }} />
    {onCancel && <Button onClick={onCancel}>{t('action.cancel.action')}</Button>}
    <Button kind="primary" disabled={!link.trim() || busy} onClick={() => void add()}>{busy ? t('memo.repository.checking.status') : t('action.add.action')}</Button>
    {access.help}
  </Inline>
}

export function MemoRepositories({ model }: { model: DSControlModel }) {
  const repositories = (model.snapshot?.memo?.repositories ?? []).filter(repository => !repository.builtIn)
  const [adding, setAdding] = useState(false)
  const remove = async (repository: MemoRepository) => {
    if (await model.confirmDiscard(t('memo.repository.delete.question', { name: repository.label }))) await model.deleteMemoRepository(repository.id)
  }
  return <>
    {repositories.length > 0 && <Rows>
      {repositories.map(repository => <Row key={repository.id} title={repository.label} range={repository.host}>
        <DeleteButton label={t('memo.repository.delete.label', { name: repository.label })} onClick={() => void remove(repository)} />
      </Row>)}
    </Rows>}
    {adding ? <RepositoryForm model={model} onSaved={() => setAdding(false)} onCancel={() => setAdding(false)} />
      : <Inline><AddButton onClick={() => setAdding(true)}>{t('memo.repository.add.action')}</AddButton></Inline>}
  </>
}

/** Design VOICE (S7 返工四): the 随手记 tab's own settings — where notes go, what is recording, the repositories and
 * (AC-COVER B10) tidying after recording. */
export function MemoSettings({ model }: { model: DSControlModel }) {
  const memo = model.snapshot?.memo
  if (!memo) return null
  return <>
    <Card title={t('memo.settings.title')}>
      <Rows>
        {/* No path here (维护人 12-28): the folder is opened, not read. */}
        <Row title={t('memo.folder.label')}>
          <Button onClick={() => void model.revealMemoFolder()}>{t('action.open.action')}</Button>
          <Button onClick={() => void model.setMemoFolder()}>{t('memo.folder.change.action')}</Button>
        </Row>
      </Rows>
      <Notice>{memo.recording ? t('memo.recording.status') : memo.pending.length ? t('memo.pending.status', { count: memo.pending.length, seconds: memo.pending.filter(item => item.state === 'processing').length }) : t('memo.idle.status')}</Notice>
    </Card>
    <Card title={t('memo.repositories.title')} help={{ title: t('memo.repositories.title'), paragraphs: [{ text: t('memo.repository.hint') }] }}>
      {memo.feedback !== undefined && <Rows>
        <Row title={t('memo.feedback.title')} hint={t('memo.feedback.status')}>
          <Switch label={t('memo.feedback.title')} checked={memo.feedback} onChange={on => void model.setMemoFeedback(on)} />
        </Row>
      </Rows>}
      <MemoRepositories model={model} />
    </Card>
    <MemoTidySettings model={model} />
  </>
}
