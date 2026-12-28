// PADUI 8.1：随手记悬浮面板的整理表单，整张搬进网页，手柄能从头走到尾。
// MP-01（design.md §3.16）：从上到下只有五样——光色斜条（录音时间、长度）、大字标题、正文（一张纸，占掉剩下的高度）、
// 一行标签、一行动作（左：去向的下拉；右：红色垃圾桶、保存）。△ 保存；○ 先收起展开的东西，再按就是垃圾桶。
// 垃圾桶就是原来的「取消」：会把这次录音和文字彻底删掉，所以不管改没改都先问一句。
// 保存后面板照旧走「提 issue」：结果页上 ✕ 按焦点所在的按钮（重试 / 完成），○ 等于「完成」。
// M2（GH#6）：整张只用手柄、不挪鼠标。十字键上下在行之间走；标签行左右走标签片、✕ 选上 / 取消，
// 最后一片「新标签」✕ 开小输入；去向是下拉（SHAPE-06：全 App 一种，头上只写仓库短名），✕ 或 R2 按到底（扳机上有抽屉的阻力）拉开，
// 里面上下选、✕ 定、○ 收起。✕ 确认、○ 返回，和全 App 一样（issue 里按日版写的「○ 确认」不采用）。底栏一打开就写着这几个键（PadProvider `shown`）。
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Button, DeleteButton, DeleteIcon, Inline, Moment, Notice, Select, SoundStrip, TextField } from '../blocks'
import { MarkdownEditor, type FileSource } from '../components/MarkdownEditor'
import { TagPicker } from '../components/TagPicker'
import { t } from '../i18n'
import { shapeCell, type IssueAccess } from '../contracts'
import { useIssueAccess } from './access'
import { issueName, repositoryName, repositoryOption } from './repository'

/** 面板交给网页的一条录音。`target` 空 = 只存随手记。 */
export interface PanelReview {
  stamp: string; seconds: number; title: string; text: string; engine?: string | null
  known: string[]; tags: string[]; repositories: { id: string; label: string }[]; target: string
}
/** 提 issue 的进展：正在提、提好了（链接）、没提成（原因）；`held`：存好了，先整理再提或整理没成（面板给的一句话），只能「完成」。 */
export type PanelIssue =
  | { state: 'raising'; label: string }
  | { state: 'held'; label: string; notice: string }
  | { state: 'done'; label: string; link: string; notice?: string | null }
  | { state: 'failed'; label: string; error: string; repository?: string }
/** 表单发给面板的消息（面板每条都回复）。正文的改动照旧用 `change`。 */
export type PanelFormMessage =
  | { type: 'form'; title: string; tags: string[]; target: string }
  | { type: 'save' }
  | { type: 'discard' }
  | { type: 'addRepository'; link: string }
  | { type: 'issueAccess'; target: string }
  | { type: 'retry' }
  | { type: 'done' }
  | { type: 'openLink' }
  /** MP-01: the sound card's player; each answers `PanelPlayback`. */
  | { type: 'play' } | { type: 'pause' } | { type: 'playback' } | { type: 'seek'; at: number }
/** What the panel's player answers: whether it plays, where it is, how long the recording is, how fast it plays. */
export interface PanelPlayback { playing?: boolean; position?: number; duration?: number; rate?: number; error?: string }

/** The panel answers as the main window's `issueAccess`; an older one answers nothing. */
const asks = (post: (message: PanelFormMessage) => Promise<unknown>) => async (target: string) => await post({ type: 'issueAccess', target }) as IssueAccess | null

export function PanelForm({ review, sound, text, onText, addFiles, post }: {
  review: PanelReview; sound?: ReactNode; text: string; onText: (text: string) => void
  addFiles: (source: FileSource) => Promise<string[] | null>; post: (message: PanelFormMessage) => Promise<unknown>
}) {
  const [title, setTitle] = useState(review.title)
  const [tags, setTags] = useState(review.tags)
  // MP-01 / design.md §3.16.8: raising an issue is never the default — the panel always opens on 「只存随手记」 and
  // remembers no repository from the last note.
  const [target, setTarget] = useState('')
  const [asking, setAsking] = useState(false)
  // A repository added here joins the list at once (the panel answers its id and name).
  const [repositories, setRepositories] = useState(review.repositories)
  const form = (next: Partial<{ title: string; tags: string[]; target: string }>) => {
    const value = { title, tags, target, ...next }
    if (next.title !== undefined) setTitle(next.title)
    if (next.tags) setTags(next.tags)
    if (next.target !== undefined) setTarget(next.target)
    void post({ type: 'form', ...value })
  }
  const access = useIssueAccess(asks(post))
  // Without GitHub the note is a note: the choice goes back to 只存随手记, and the reason is told.
  const choose = async (next: string) => { form({ target: next }); if (next && next !== 'new' && !await access.check(next)) form({ target: '' }) }
  const save = () => { if (target !== 'new') void post({ type: 'save' }) }
  return <form className="memo-panel-form" aria-label={t('memo.review.title')} onSubmit={event => { event.preventDefault(); save() }}>
    {/* MP-01 (design.md §3.16): five things, top to bottom — the sound card, the title, the text, the tags, the actions. */}
    {sound}
    {/* 8.1：打开时焦点落在标题。 */}
    <TextField look="title" live autoFocus className="memo-panel-title" label={t('memo.heading.label')} value={title} maxLength={80} onCommit={next => form({ title: next })} onEnter={save} />
    {/* The tags stand on the sheet's lower edge, beside the paperclip (维护人 12-10: the room goes to the sound and the text). */}
    <MarkdownEditor plain label={t('memo.body.label')} value={text} onChange={onText} addFiles={addFiles} minHeight={0}
      foot={<TagPicker line known={review.known} value={tags} onChange={next => form({ tags: next })} />} />
    {target === 'new' && <AddRepository post={post} onAdded={(id, label) => { setRepositories(list => list.some(item => item.id === id) ? list : [...list, { id, label }]); form({ target: id }) }} onCancel={() => form({ target: '' })} />}
    <Inline spread>
      {/* SHAPE-07: the head says the repository's short name; the list adds the platform and the owner. */}
      <Select pull label={t('memo.destination.label')} value={target} onValueChange={next => void choose(next)}>
        <option value="">{t('memo.destination.memo.name')}</option>
        {repositories.map(repository => repositoryOption(repository.id, repository.label))}
        <option value="new">{t('memo.destination.new.name')}</option>
      </Select>
      {/* 「取消」is the bin: it deletes the recording and its text, so it asks first (○ anywhere here is the same). */}
      <DeleteButton round data-pad-back="" onClick={() => setAsking(true)} />
      <Button kind="primary" round type="submit" data-pad-primary="" disabled={target === 'new'}>{t('action.save.action')}</Button>
    </Inline>
    {access.help}
    {asking && <Discard onAnswer={yes => { setAsking(false); if (yes) void post({ type: 'discard' }) }} />}
  </form>
}

/** 「去向」选了「新配置一个仓库…」：填仓库地址，面板检查后把新的去向交回来。 */
function AddRepository({ post, onAdded, onCancel }: { post: (message: PanelFormMessage) => Promise<unknown>; onAdded: (id: string, label: string) => void; onCancel: () => void }) {
  const [link, setLink] = useState('')
  const [error, setError] = useState('')
  const access = useIssueAccess(asks(post))
  const add = async () => {
    if (!await access.check(link.trim())) return
    const answer = await post({ type: 'addRepository', link: link.trim() }) as { id?: unknown; label?: unknown; error?: unknown } | null
    if (typeof answer?.id === 'string') onAdded(answer.id, typeof answer.label === 'string' ? answer.label : answer.id)
    else setError(typeof answer?.error === 'string' ? answer.error : t('memo.repository.add.error'))
  }
  return <>
    <Inline>
      <TextField live className="memo-grow" label={t('memo.repository.url.label')} placeholder={t('memo.repository.url.hint')} value={link} onCommit={next => { setLink(next); setError('') }} onEnter={() => { if (link.trim()) void add() }} />
      <Button disabled={!link.trim()} onClick={() => void add()}>{t('action.add.action')}</Button>
      <Button kind="quiet" onClick={onCancel}>{t('memo.repository.skip.action')}</Button>
    </Inline>
    <Notice tone="error">{error}</Notice>
    {access.help}
  </>
}

/** 删除确认：焦点先在「返回」上（3.11），○ 也是「返回」。 */
function Discard({ onAnswer }: { onAnswer: (yes: boolean) => void }) {
  return <Moment label={t('memo.delete.question')} title={t('memo.delete.question')} sentence={t('memo.delete.hint')} onClose={() => onAnswer(false)}>
    <Inline>
      <Button autoFocus onClick={() => onAnswer(false)}>{t('action.back.action')}</Button>
      <Button kind="danger" icon={<DeleteIcon />} onClick={() => onAnswer(true)}>{t('action.delete.action')}</Button>
    </Inline>
  </Moment>
}

/** 保存后提 issue 的结果页。MP-01（design.md §3.16.6）：同一套——声音条照旧在顶上，大字写「提议题 · 仓库」，下面一句话，动作一行在右。 */
export function PanelIssueResult({ issue, sound, post }: { issue: PanelIssue; sound?: ReactNode; post: (message: PanelFormMessage) => Promise<unknown> }) {
  const done = useRef<HTMLButtonElement>(null)
  const finished = issue.state !== 'raising'
  const access = useIssueAccess(asks(post))
  useEffect(() => { if (finished) done.current?.focus() }, [finished])
  const retry = async () => { if (await access.check(issue.state === 'failed' ? issue.repository ?? '' : '')) void post({ type: 'retry' }) }
  const heading = t('memo.issue.head.label', { repository: repositoryName(issue.label).name })
  return <section className="memo-panel-form" data-result="" aria-label={t('memo.issue.action')}>
    {sound}
    <h2 className="memo-panel-heading">{heading}</h2>
    <div className="memo-panel-said">
      {issue.state === 'raising' && <Notice>{t('memo.issue.saving.status')}</Notice>}
      {issue.state === 'done' && <Notice tone="error">{issue.notice}</Notice>}
      {issue.state === 'done' && <Notice>{t('memo.issue.done.label')}<Button kind="quiet" className="memo-issue-link" title={t('memo.open.label')} onClick={() => void post({ type: 'openLink' })}>{issueName(issue.link)}</Button></Notice>}
      {issue.state === 'held' && <Notice>{issue.notice}</Notice>}
      {issue.state === 'failed' && <Notice tone="error">{t('memo.issue.failedLater.error', { reason: issue.error })}</Notice>}
    </div>
    <Inline>
      {issue.state === 'failed' && <Button round onClick={() => void retry()}>{t('action.retry.action')}</Button>}
      <Button kind="primary" round ref={done} data-pad-back="" disabled={!finished} onClick={() => void post({ type: 'done' })}>{finished ? t('action.done.action') : t('memo.issue.busy.status')}</Button>
    </Inline>
    {access.help}
  </section>
}

/**
 * MP-01 (design.md §3.16.1): the recording's sound card on top of the panel — the live card of 光, kept as it was once
 * the recording is over (维护人 12-10: the look stays): play / pause where the dot was, the bars run past the red line
 * while it plays (a click or ← → on the controller seeks), when it was made and the time. Playing is the panel's (native); while it plays the card asks where it is a few times a second.
 */
export function PanelSound({ peaks, cell, seconds, stamp, post }: { peaks: number[]; cell?: number; seconds: number; stamp: string; post: (message: PanelFormMessage) => Promise<unknown> }) {
  // Until it plays, "now" is the end: the card looks as it did the moment the recording stopped.
  const [state, setState] = useState<{ playing: boolean; position: number; duration: number; rate: number }>({ playing: false, position: seconds, duration: seconds, rate: 1 })
  const ask = async (message: PanelFormMessage) => {
    const answer = await post(message).catch(() => null) as PanelPlayback | null
    if (!answer || typeof answer !== 'object') return
    setState(now => ({ playing: !!answer.playing, position: typeof answer.position === 'number' ? answer.position : now.position,
      duration: typeof answer.duration === 'number' && answer.duration > 0 ? answer.duration : now.duration, rate: typeof answer.rate === 'number' ? answer.rate : now.rate }))
  }
  useEffect(() => {
    if (!state.playing) return
    const timer = setInterval(() => void ask({ type: 'playback' }), 250)
    return () => clearInterval(timer)
  }, [state.playing])   // eslint-disable-line react-hooks/exhaustive-deps -- `ask` only posts and sets
  const { duration } = state
  return <SoundStrip kept tone="acid" className="memo-panel-sound" label={t('player.position.label')} peaks={peaks} cell={cell ?? shapeCell}
    seconds={duration} position={Math.min(state.position, duration)} onSeek={at => void ask({ type: 'seek', at })} step={10} heading={stamp}
    playing={state.playing} speed={state.rate} onPlay={() => void ask({ type: state.playing ? 'pause' : 'play' })} />
}
