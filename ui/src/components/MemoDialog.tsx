// Design VOICE R6: after a recording is transcribed, review it: title, text, tags. Closing the window also saves it as a note.
import { useEffect, useRef, useState } from 'react'
import type { MemoPending } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { Button, Drawer, Hint, Inline, Moment, Notice, Row, Rows, Select, TextField } from '../blocks'
import { TagPicker } from './TagPicker'
import { MarkdownEditor } from './MarkdownEditor'
import { RepositoryForm } from './MemoRepositories'
import { tidyReasonInline } from './MemoTidySettings'
import { t } from '../i18n'
import { issueName, repositoryName, repositoryOption } from '../memo/repository'
import { useIssueAccess } from '../memo/access'
import './memo.css'

/** The date and time first, then the start of the text, so long recordings keep short titles. */
export const memoTitle = (memo: MemoPending): string =>
  `${memo.stamp} ${(memo.text ?? '').replace(/\s+/g, ' ').trim().slice(0, 20)}`.trim()

/**
 * A note being raised as an issue from the review window: `since` is the last result before this attempt; `note` its id,
 * which stays when tidying renames the file (`name` then follows the result).
 */
interface Raising { name: string; note: string | null; repository: string; since: number }

export function MemoDialog({ model }: { model: DSControlModel }) {
  const [raising, setRaising] = useState<Raising | null>(null)
  /** Recordings whose transcription window was closed: they come back as the review window once transcribed. */
  const [hidden, setHidden] = useState<string[]>([])
  if (raising) return <IssueResult model={model} raising={raising} retry={name => setRaising({ ...raising, name, since: model.snapshot?.memo?.issues?.done?.id ?? 0 })} close={() => setRaising(null)} />
  const pending = (model.snapshot?.memo?.pending ?? []).filter(item => !item.typed)
  const memo = pending.find(item => item.state !== 'processing')
  if (memo) return <MemoReview key={memo.id + memo.state} model={model} memo={memo} known={model.snapshot?.memo?.tags ?? []} onRaise={setRaising} />
  const working = pending.find(item => item.progress && !hidden.includes(item.id))
  return working ? <MemoProgress key={working.id} memo={working} onClose={() => setHidden(ids => [...ids, working.id])} /> : null
}

/**
 * Design VOICE R15 follow-up: while transcribing, show where it is, so a long wait does not look like a failure.
 * 11-30: it can always be closed — a transcription that never ended (an empty recording) left no way out.
 */
function MemoProgress({ memo, onClose }: { memo: MemoPending; onClose: () => void }) {
  const [elapsed, setElapsed] = useState(0)
  useEffect(() => { const timer = setInterval(() => setElapsed(seconds => seconds + 1), 1000); return () => clearInterval(timer) }, [])
  const progress = memo.progress!, percent = progress.fraction === null ? null : Math.round(progress.fraction * 100)
  return <Moment label={t('memo.transcribing.title')} title={t('memo.transcribing.title')} onClose={onClose}
    sentence={t('memo.stamp.status', { time: memo.time, minutes: Math.floor(memo.seconds / 60), seconds: memo.seconds % 60 })}>
    <Notice>{t('memo.progress.status', { stage: progress.stage, percent: percent !== null && ` ${percent}%`, elapsed })}</Notice>
    <progress className="memo-progress" aria-label={t('memo.progress.label')} {...percent !== null ? { max: 100, value: percent } : {}} />
    {progress.text && <p className="memo-partial">{progress.text}</p>}
    <Hint>{t('memo.transcribing.hint')}</Hint>
    <Inline><Button kind="primary" autoFocus onClick={onClose}>{t('action.close.action')}</Button></Inline>
  </Moment>
}

/**
 * Design VOICE R8 follow-up: 保存 with a repository stays in the window until the issue's link or the reason is back.
 * AC-COVER B10 (11-30 试用): a note to be tidied is raised once tidied, minutes later and under a new name, so the window
 * says so and can be closed; when tidying fails it asks, as the notes page does, whether to raise the text as it is.
 */
function IssueResult({ model, raising, retry, close }: { model: DSControlModel; raising: Raising; retry: (name: string) => void; close: () => void }) {
  const memo = model.snapshot?.memo, done = memo?.issues?.done
  const result = done && done.id > raising.since && (done.name === raising.name || (!!raising.note && done.note === raising.note)) ? done : null
  const tidy = raising.note ? memo?.tidy?.notes?.[raising.note] ?? null : null
  const stage = result ? 'done'
    : tidy?.raise && tidy.state !== 'failed' ? 'tidying'
      : tidy?.state === 'failed' && tidy.raise ? 'ask'
        : tidy?.state === 'failed' && !memo?.issues?.raising?.length ? 'notRaised' : 'raising'
  const found = memo?.repositories?.find(repository => repository.id === raising.repository)?.label
  const label = found ? repositoryName(found).name : t('memo.repository.name')
  const access = useIssueAccess(model.issueAccess)
  const again = async () => { if (!await access.check(raising.repository)) return; const name = result?.name ?? raising.name; retry(name); void model.raiseIssue(name, raising.repository) }
  const resolve = async (raise: boolean) => { if (raise && !await access.check(raising.repository)) return; if (raising.note) void model.resolveMemoTidy(raising.note, raise) }
  return <Moment label={t('memo.issue.action')} title={t('memo.issue.action')} sentence={label} onClose={() => { if (stage !== 'raising') close() }}>
    {stage === 'raising' && <><Notice>{t('memo.issue.saving.status')}</Notice><progress className="memo-progress" aria-label={t('memo.issue.progress.label')} /></>}
    {stage === 'tidying' && <Notice>{t('memo.issue.afterTidy.status')}</Notice>}
    {stage === 'ask' && <Notice tone="error">{t('memo.tidy.failedRaise.status', { reason: tidyReasonInline(tidy?.reason) })}</Notice>}
    {stage === 'notRaised' && <Notice>{t('memo.tidy.notRaised.status')}</Notice>}
    <Notice tone="error">{result?.notice}</Notice>
    {result?.link && <Notice>{t('memo.issue.done.label')}<Button kind="quiet" className="memo-issue-link" title={t('memo.open.label')} onClick={() => void model.openIssue(result.link!)}>{issueName(result.link)}</Button></Notice>}
    {result?.error && <Notice tone="error">{t('memo.issue.failedLater.error', { reason: result.error })}</Notice>}
    <Inline>
      {result?.error && <Button onClick={() => void again()}>{t('action.retry.action')}</Button>}
      {stage === 'ask' && <>
        <Button onClick={() => void resolve(true)}>{t('memo.tidy.raiseOriginal.action')}</Button>
        <Button onClick={() => void resolve(false)}>{t('memo.tidy.notNow.action')}</Button>
      </>}
      <Button kind="primary" autoFocus disabled={stage === 'raising'} onClick={close}>{stage === 'raising' ? t('memo.issue.busy.status') : t('action.done.action')}</Button>
    </Inline>
    {access.help}
  </Moment>
}

function MemoReview({ model, memo, known, onRaise }: { model: DSControlModel; memo: MemoPending; known: string[]; onRaise: (raising: Raising) => void }) {
  const [title, setTitle] = useState(() => memoTitle(memo))
  const [text, setText] = useState(memo.text ?? '')
  const [tags, setTags] = useState<string[]>([])
  const [target, setTarget] = useState('')
  const access = useIssueAccess(model.issueAccess)
  // Without GitHub the note is a note: the choice goes back to 只存随手记, and the reason is told.
  const choose = async (next: string) => { setTarget(next); if (next && next !== 'new' && !await access.check(next)) setTarget('') }
  const repositories = model.snapshot?.memo?.repositories ?? []
  // The drawer slides out before its close callback. On a refused write reopen
  // just the drawer, keeping the title, transcript, tags and destination above it.
  const [attempt, setAttempt] = useState(0)
  const saving = useRef(false)
  const dismissed = useRef(false)
  const [writeFailed, setWriteFailed] = useState(false)
  // Design VOICE R8: closing the window only saves the note; the chosen repository is used by 保存.
  const save = async (repository?: string, closing = false) => {
    if (closing) dismissed.current = true
    if (saving.current) return
    saving.current = true
    const since = model.snapshot?.memo?.issues?.done?.id ?? 0
    const saved = await model.finishMemo(memo.id, title.trim().slice(0, 80) || memoTitle(memo), text, tags, repository)
    saving.current = false
    setWriteFailed(!saved)
    if (!saved && dismissed.current) setAttempt(n => n + 1)
    dismissed.current = false
    if (saved && repository) onRaise({ ...saved, repository, since })
  }
  return <Drawer key={attempt} wide title={t('memo.review.title')} onClose={() => void save(undefined, true)}>
    {writeFailed && model.error && <Notice tone="error">{model.error.message}</Notice>}
    <Hint>{t('memo.stamp.short.status', { time: memo.time, minutes: Math.floor(memo.seconds / 60), seconds: memo.seconds % 60 })}</Hint>
    {memo.error && <Notice tone="error">{t('memo.transcribe.failed.error', { reason: memo.error })}</Notice>}
    <Rows>
      <Row title={t('memo.heading.label')}><TextField live className="memo-grow" label={t('memo.heading.label')} value={title} maxLength={80} onCommit={setTitle} /></Row>
    </Rows>
    <MarkdownEditor label={t('memo.transcript.label')} value={text} onChange={setText} addFiles={model.addMemoFiles} />
    {memo.engine && <Hint>{t('memo.engine.status', { engine: memo.engine })}</Hint>}
    <TagPicker known={known} value={tags} onChange={setTags} />
    <Rows>
      <Row title={t('memo.destination.label')} hint={t('memo.destination.hint')}>
        <Select label={t('memo.destination.label')} value={target} onValueChange={next => void choose(next)}>
          <option value="">{t('memo.destination.memo.name')}</option>
          {repositories.map(repository => repositoryOption(repository.id, repository.label))}
          <option value="new">{t('memo.destination.new.name')}</option>
        </Select>
      </Row>
    </Rows>
    {target === 'new' && <RepositoryForm model={model} onSaved={setTarget} onCancel={() => setTarget('')} />}
    <Inline>
      {memo.error && <Button onClick={() => void model.retryMemo(memo.id)}>{t('memo.transcribe.retry.action')}</Button>}
      <Button kind="primary" autoFocus disabled={target === 'new'} onClick={() => void save(target || undefined)}>{t('action.save.action')}</Button>
    </Inline>
    {access.help}
  </Drawer>
}
