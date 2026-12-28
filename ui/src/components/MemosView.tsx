// Design VOICE §9 (R10–R14): browse the notes folder by tag and text; play a note's recording, edit it, transcribe it again.
// The Markdown files are the only data: the list is read from disk whenever the tab opens or the window comes back.
import { Fragment, useCallback, useEffect, useRef, useState } from 'react'
import type { MemoNote, MemoOriginal, MemoSummary, MemoTidyNote } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { FolderSearch, Search } from 'lucide-react'
import { ActionRow, Button, CopyButton, DeleteButton, DeleteIcon, Hint, Inline, InlineName, ListDetail, Moment, Notice, OpenRow, Rows, Segmented, Select, Tag, TextField, noSlab, useSlab } from '../blocks'
import { previewHTML } from '../core/markdownPreview'
import { MarkdownEditor } from './MarkdownEditor'
import { TagPicker } from './TagPicker'
import { clock, MemoPlayerBar } from './MemoPlayerBar'
import { MemoSettings } from './MemoRepositories'
import { tidyMark, tidyReasonInline } from './MemoTidySettings'
import { currentLanguage, t } from '../i18n'
import { issueName, issueRuns, repositoryName, repositoryOption } from '../memo/repository'
import { useIssueAccess } from '../memo/access'
import './memo.css'

/** Notes carrying every chosen tag, whose title or text contains the search. */
export const filterMemos = (memos: MemoSummary[], tags: string[], query: string): MemoSummary[] => {
  const words = query.trim().toLowerCase().split(/\s+/).filter(Boolean)
  return memos.filter(memo => tags.every(tag => memo.tags.includes(tag)) &&
    words.every(word => `${memo.title}\n${memo.text}`.toLowerCase().includes(word)))
}
/** ST-08 (STAGE §4.3, 纸面阅读): no slab; the list is a shaded column of about 28%, the note is read on the paper. */
export const memoSlab = noSlab
/** Which text the reading pane shows: the note as it is now (tidied, when an Agent tidied it), or its version 1. */
export type MemoVersion = 'now' | 'original'

/** ST-16E E-07: a default title starts with its stamp (「2026-11-16 1530 …」, MemoNote.stamp). Read, the stamp is a fact of the
 *  note, not its name: the words are the title, the time goes with the length. A title that is only a stamp stays whole. */
export function titleParts(title: string): { words: string; time?: string } {
  const found = /^(\d{4})-(\d\d)-(\d\d) (\d\d)(\d\d)\s+(\S[\s\S]*)$/.exec(title)
  if (!found) return { words: title }
  const [, year, month, day, hour, minute, words] = found
  return { words, time: `${year === String(new Date().getFullYear()) ? '' : `${year}-`}${month}-${day} ${hour}:${minute}` }
}

interface Open { name: string; note: MemoNote; title: string; tags: string[]; text: string }
const changed = (open: Open | null) => !!open && (open.title !== open.note.title || open.text !== open.note.text || open.tags.join('\n') !== open.note.tags.join('\n'))

/** SETTINGS-REACH: 设置 sends the user here for the tab's own settings: the next time the page mounts it shows them. */
let wantsSettings = false
export const returnToMemoSettings = () => { wantsSettings = true }

export function MemosView({ model, onDirty }: { model: DSControlModel; onDirty?: (dirty: boolean) => void }) {
  const [memos, setMemos] = useState<MemoSummary[]>([])
  /** The folder has been read once (until then an empty list is not 「还没有随手记」). */
  const [loaded, setLoaded] = useState(false)
  const [known, setKnown] = useState<string[]>([])
  const [filter, setFilter] = useState<string[]>([])
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState<Open | null>(null)
  const [message, setMessage] = useState('')
  const [settings, setSettings] = useState(() => wantsSettings)
  // Used up once shown (StrictMode renders twice, and the second must see it too).
  useEffect(() => { wantsSettings = false }, [])
  const dirty = changed(open)
  const memo = model.snapshot?.memo, player = memo?.player?.name === open?.name ? memo?.player : null
  const retranscribed = memo?.retranscribed, applied = useRef<unknown>(null)
  const repositories = memo?.repositories ?? [], [target, setTarget] = useState('')
  const raising = !!open && !!memo?.issues?.raising.includes(open.name), issueError = memo?.issues?.error?.name === open?.name ? memo?.issues?.error?.error : null
  const issueNotice = memo?.issues?.done?.name === open?.name ? memo?.issues?.done?.notice : null
  const done = memo?.issues?.done
  // AC-COVER B10: the status has the notes not yet tidied; a tidied one's mark comes with the list.
  const tidyNotes = memo?.tidy?.notes, running = memo?.tidy?.running ?? null
  const tidyOf = (item: MemoSummary | undefined): MemoTidyNote | null => !item?.id ? null
    : tidyNotes ? tidyNotes[item.id] ?? (item.tidy?.state === 'tidied' ? item.tidy : null) : item.tidy ?? null
  const summary = open ? memos.find(item => item.name === open.name) : undefined
  const openTidy = tidyOf(summary)
  /** The open note's id: tidying may rename its file while it is open (and while it plays). */
  const openID = useRef<string | null>(null)
  if (summary?.id) openID.current = summary.id
  /** The open note's version 1 (`undefined` while it is asked for, `null` when it has none) and which text is read. */
  const [original, setOriginal] = useState<MemoOriginal | null | undefined>(undefined)
  const [version, setVersion] = useState<MemoVersion>('now')
  /** STAGE §4.3: the editor comes when asked for; reading is the default. */
  const [editing, setEditing] = useState(false)
  /** The open note's file changed on disk while it had unsaved edits: saving them would be refused (`app.memo.conflict.error`). */
  const [stale, setStale] = useState(false)
  const openName = useRef<string | null>(null)
  openName.current = open?.name ?? null

  const reload = useCallback(async () => {
    const result = await model.listMemos()
    if (result) { setMemos(result.memos); setKnown(result.tags); setLoaded(true) }
  }, [model.listMemos]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    void reload()
    const back = () => { if (document.visibilityState === 'visible') void reload() }
    window.addEventListener('focus', back); document.addEventListener('visibilitychange', back)
    return () => { window.removeEventListener('focus', back); document.removeEventListener('visibilitychange', back) }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => onDirty?.(dirty), [dirty, onDirty])
  const tidyKey = tidyNotes ? `${Object.keys(tidyNotes).sort().join()}|${running ?? ''}` : null, tidyShown = useRef(tidyKey)
  useEffect(() => {
    if (tidyShown.current === tidyKey) return
    tidyShown.current = tidyKey
    void reload()
    // The open note was just tidied: read it again, unless it has edits (saving those then says it changed).
    if (open && summary?.id && !dirty && !tidyNotes?.[summary.id]) void model.readMemo(open.name).then(note => {
      if (note && note.modified !== open.note.modified) {
        setOpen(current => current?.name === open.name && !changed(current) ? { name: open.name, note, title: note.title, tags: note.tags, text: note.text } : current)
        setMessage(t('memo.tidy.done.status'))
      }
    })
  }, [tidyKey]) // eslint-disable-line react-hooks/exhaustive-deps
  // REC-LEVEL (12-08: 进度条停了、停不下来): the open note was renamed under it — tidying gives it a title. The App's
  // player follows the new name, so the page follows it too by the note's id; unedited, it reads the tidied text.
  useEffect(() => {
    if (!open || !openID.current || memos.some(item => item.name === open.name)) return
    const moved = memos.find(item => item.id === openID.current)
    if (!moved) return
    if (changed(open)) { setOpen(current => current && { ...current, name: moved.name }); return }
    void model.readMemo(moved.name).then(note => {
      if (note) setOpen(current => current?.name === open.name ? { name: moved.name, note, title: note.title, tags: note.tags, text: note.text } : current)
    })
  }, [memos]) // eslint-disable-line react-hooks/exhaustive-deps
  // ST-08 外部修改: the list read again (the window came back, a save, a tidy) says the open note's file changed since it
  // was read. Unedited, it is read again; with edits, they stay and the page says saving them would be refused.
  useEffect(() => {
    if (!open || !summary) return
    if (Math.abs(summary.modified - open.note.modified) < 1) { setStale(false); return }
    if (changed(open)) { setStale(true); return }
    const name = open.name
    void model.readMemo(name).then(note => {
      if (!note) return
      setOpen(current => current?.name === name && !changed(current) ? { name, note, title: note.title, tags: note.tags, text: note.text } : current)
      setMessage(current => current || t('memo.external.status'))
    })
    if (summary.id) void model.memoOriginal(name).then(found => { if (openName.current === name) setOriginal(found ?? null) })
  }, [memos]) // eslint-disable-line react-hooks/exhaustive-deps
  // A finished re-transcription replaces the text in the editor; saving it is still the user's call.
  useEffect(() => {
    if (!open || !retranscribed || retranscribed.name !== open.name || applied.current === retranscribed) return
    if (retranscribed.text === null && retranscribed.error === null) return
    applied.current = retranscribed
    if (retranscribed.text !== null) { setOpen({ ...open, text: retranscribed.text }); setEditing(true); setVersion('now'); setMessage(t('memo.retranscribed.status', { engine: retranscribed.engine ?? t('memo.engine.local.name') })) }
    else setMessage(t('memo.retranscribe.error', { reason: retranscribed.error }))
  }, [retranscribed, open])

  // Design VOICE R8: once an issue is raised its link is in the note; read it back, keeping any edits in progress.
  useEffect(() => {
    if (!done) return
    void reload()
    if (open?.name === done.name && done.link) setMessage(t('memo.issue.done.status', { link: issueName(done.link) }))
    if (open?.name === done.name) void model.readMemo(open.name).then(note => {
      if (note) setOpen(current => current && current.name === done.name ? { ...current, note: { ...current.note, issues: note.issues, modified: note.modified } } : current)
    })
  }, [done?.id]) // eslint-disable-line react-hooks/exhaustive-deps
  // MP-02 (design.md §3.16 #8): raising is never the default. The repository starts empty for every note and is chosen by
  // hand each time; a repository removed from the settings meanwhile is no choice.
  // SHAPE-07: with one repository there is nothing to choose: no dropdown, 「提议题」 raises to it.
  const chosen = repositories.length === 1 ? repositories[0].id : repositories.some(repository => repository.id === target) ? target : ''
  const access = useIssueAccess(model.issueAccess)
  const raise = async () => { if (open && chosen && await access.check(chosen)) void model.raiseIssue(open.name, chosen) }

  const select = async (name: string) => {
    if (name === open?.name && !settings) return
    if (dirty && !await model.confirmDiscard(t('memo.discard.question', { title: open!.title }))) return
    const note = await model.readMemo(name)
    if (!note) return
    openID.current = null; openName.current = name; setSettings(false); setTarget(''); setOpen({ name, note, title: note.title, tags: note.tags, text: note.text }); setMessage(''); applied.current = retranscribed
    setEditing(false); setVersion('now'); setStale(false); setOriginal(undefined)
    // The version 1 is asked for once, up front, so 「原文」 is offered only when there is one.
    if (memos.find(item => item.name === name)?.id) void model.memoOriginal(name).then(found => { if (openName.current === name) setOriginal(found ?? null) })
    else setOriginal(null)
  }
  /** Back to the note as it is on disk: the edits are dropped (asked first), the file is read again. */
  const reread = async () => {
    if (!open) return
    if (changed(open) && !await model.confirmDiscard(t('memo.discard.question', { title: open.title }))) return
    const note = await model.readMemo(open.name)
    if (note) { setOpen({ name: open.name, note, title: note.title, tags: note.tags, text: note.text }); setStale(false) }
  }
  /** Leaving the editor drops unsaved edits (asked first): the reading pane shows what is saved. */
  const stopEditing = async () => {
    if (!open) return
    if (changed(open)) {
      if (!await model.confirmDiscard(t('memo.discard.question', { title: open.title }))) return
      setOpen({ ...open, title: open.note.title, tags: open.note.tags, text: open.note.text }); setStale(false)
    }
    setEditing(false)
  }
  const edit = () => { setVersion('now'); setEditing(true) }
  const save = async () => {
    if (!open) return
    const title = open.title.trim().slice(0, 80) || open.note.title
    const saved = await model.saveMemo(open.name, title, open.tags, open.text, open.note.modified)
    if (!saved) return
    setOpen({ name: saved.name, title, tags: open.tags, text: open.text, note: { ...open.note, title, tags: open.tags, text: open.text, modified: saved.modified } })
    setStale(false); setMessage(t('memo.saved.status')); void reload()
  }
  // The tab's own settings (folder, repositories) take the detail pane's place.
  const openSettings = async () => {
    if (dirty && !await model.confirmDiscard(t('memo.discard.question', { title: open!.title }))) return
    setOpen(null); setMessage(''); setSettings(true)
  }
  const trash = async (name = open?.name, title = open?.note.title) => {
    if (!name || !await model.confirmDiscard(t('memo.trash.question', { title }))) return
    if (await model.trashMemo(name)) { if (name === open?.name) { setOpen(null); setMessage(''); setEditing(false) } void reload() }
  }
  // AC-COVER B10: the note before dsctl first changed it (its version 1); writing it back keeps today's as a version.
  const restore = async () => {
    if (!open) return
    if (dirty && !await model.confirmDiscard(t('memo.discard.question', { title: open.title }))) return
    if (!await model.confirmDiscard(t('memo.original.restore.question'))) return
    const saved = await model.restoreMemoOriginal(open.name, open.note.modified)
    if (!saved) return
    const note = await model.readMemo(saved.name)
    if (note) setOpen({ name: saved.name, note, title: note.title, tags: note.tags, text: note.text })
    setVersion('now'); setEditing(false); setStale(false); setMessage(t('memo.original.restored.status')); void reload()
    void model.memoOriginal(saved.name).then(found => { if (openName.current === saved.name) setOriginal(found ?? null) })
  }
  const resolveTidy = async (raise: boolean) => {
    if (raise && openTidy?.raise && !await access.check(openTidy.raise)) return
    if (summary?.id && await model.resolveMemoTidy(summary.id, raise)) setMessage(raise ? t('memo.issue.busy.status') : t('memo.tidy.notRaised.status'))
  }
  // MP-02 (design.md §3.16 #9): the note's Markdown, the whole file; the open note with unsaved edits as it is on screen.
  const markdownOf = (name: string) => () => model.memoMarkdown(name, open?.name === name && changed(open) ? { title: open.title, tags: open.tags, text: open.text } : undefined)
  const retranscribe = async () => {
    if (open && await model.retranscribeMemo(open.name)) setMessage(t('memo.retranscribing.status'))
  }

  const shown = filterMemos(memos, filter, query)
  // TASTE-512: no notes yet is a moment on the whole page (what a note is, and the way to the settings); otherwise the
  // list is on the slab and the note, or a moment saying to pick one, is on the paper.
  const none = loaded && memos.length === 0 && !settings
  useSlab(memoSlab)
  const list = <>
    {/* M3: the tab's settings are a row of their own, first in the list, not a small button. */}
    <OpenRow title={t('memo.settings.title')} current={settings} onOpen={() => void openSettings()} />
    <TextField live label={t('memo.search.label')} placeholder={t('memo.search.hint')} icon={<Search size={14} aria-hidden="true" />} value={query} onCommit={setQuery} />
    {known.length > 0 && <TagPicker label={t('memo.filter.label')} known={known} value={filter} onChange={setFilter} add={false} />}
    <Hint>{t('memo.count.status', { shown: shown.length, total: memos.length })}</Hint>
    <Rows label={t('memo.list.label')}>
      {shown.map(item => <OpenRow stack key={item.name} title={titleParts(item.title || item.name).words} label={item.title || item.name} current={item.name === open?.name && !settings}
        value={[...(titleParts(item.title).time ? [titleParts(item.title).time] : []), clock(item.seconds), ...(item.issues?.length ? [item.issues.length > 1 ? t('memo.issues.status', { count: item.issues.length }) : t('memo.issue.status')] : []),
          ...(tidyOf(item) ? [tidyMark(tidyOf(item)!)] : [])].join(' · ')}
        onOpen={() => void select(item.name)}
        options={[
          { label: t('memo.reveal.action'), icon: <FolderSearch size={14} aria-hidden="true" />, onSelect: () => void model.revealMemo(item.name) },
          { label: t('memo.trash.action'), icon: <DeleteIcon />, onSelect: () => void trash(item.name, item.title || item.name) },
        ]} />)}
    </Rows>
  </>
  // ST-08 (STAGE §4.3): the note is read on the paper — its title, then the text as Markdown, the player pinned under it.
  // 「原文」 shows the note's version 1 in the same place; the player is not touched, so it keeps its position. The
  // tidied text is not tied to the recording sentence by sentence: there are no time marks in it, made up or counted.
  const tidied = (openTidy ?? summary?.tidy)?.state === 'tidied'
  const showing = version === 'original' && original ? original : null
  const heading = titleParts(open?.title || open?.name || '')
  const meta = open ? [...(heading.time && !editing ? [heading.time] : []), clock(open.note.seconds), ...open.tags, ...(open.note.audio ? [] : [t('memo.audio.missing.status')])].join(' · ') : ''
  const detail = settings ? <MemoSettings model={model} /> : open ? <article className="memo-note" data-editing={editing || undefined} aria-label={t('memo.detail.label')}>
    <div className="memo-note-head">
      {editing
        ? <TextField live className="memo-grow" label={t('memo.heading.label')} value={open.title} maxLength={80} onCommit={title => setOpen(current => current && { ...current, title })} />
        : <h2 className="memo-note-title">{heading.words}</h2>}
      {original && <Segmented label={t('memo.version.label')} value={version} onChange={setVersion}
        options={[{ value: 'now', label: tidied ? t('memo.version.tidied.name') : t('memo.version.now.name') }, { value: 'original', label: t('memo.original.title') }]} />}
    </div>
    <Hint>{showing ? t('memo.original.saved.hint', { time: new Date(showing.saved).toLocaleString(currentLanguage()) }) : meta}</Hint>
    {openTidy?.state === 'running' && <Hint tone="warning">{t('memo.tidy.runningOpen.hint')}</Hint>}
    {openTidy?.state === 'failed' && openTidy.raise && <>
      <Notice tone="error">{t('memo.tidy.failedRaise.status', { reason: tidyReasonInline(openTidy.reason) })}</Notice>
      <Inline>
        <Button kind="primary" onClick={() => void resolveTidy(true)}>{t('memo.tidy.raiseOriginal.action')}</Button>
        <Button onClick={() => void resolveTidy(false)}>{t('memo.tidy.notNow.action')}</Button>
      </Inline>
    </>}
    {showing
      ? <p className="memo-original" aria-label={t('memo.original.title')}>{showing.text}</p>
      : editing ? <>
        <TagPicker known={known} value={open.tags} onChange={tags => setOpen({ ...open, tags })} />
        <MarkdownEditor key={open.name} label={t('memo.body.label')} value={open.text} onChange={text => setOpen(current => current && { ...current, text })} addFiles={model.addMemoFiles} minHeight={140} />
      </>
      : <div className="memo-reading" role="document" aria-label={t('memo.body.label')} dangerouslySetInnerHTML={{ __html: previewHTML(open.text) }} />}
    {/* SHAPE-07: on the left 「议题」 and the issues raised (the repository's short name, then a mark 「#号 ↗」 for each), on
        the right the repository (its short name; only when there are two or more) and the button. */}
    {(open.note.issues?.length || repositories.length > 0) && <Inline label={t('memo.issue.label')} end={repositories.length > 0 && <>
      {repositories.length > 1 && <Select label={t('memo.issue.to.label')} placeholder={t('memo.issue.to.placeholder')} value={chosen} onValueChange={next => setTarget(next)}>
        {repositories.map(repository => repositoryOption(repository.id, repository.label))}
      </Select>}
      <Button disabled={raising || dirty || !chosen} title={dirty ? t('memo.issue.saveFirst.action') : !chosen ? t('memo.issue.chooseFirst.hint') : repositories.length === 1 ? t('memo.issue.toOne.hint', { repository: repositoryName(repositories[0].label).name }) : undefined} onClick={() => void raise()}>{raising ? t('memo.issue.busy.status') : open.note.issues?.length ? t('memo.issue.again.action') : t('memo.issue.action')}</Button>
    </>}>
      <InlineName>{t('memo.issue.label')}</InlineName>
      {issueRuns(open.note.issues ?? []).map(run => <Fragment key={run.issues[0].link}>
        {run.repository && <InlineName>{run.repository}</InlineName>}
        {run.issues.map(issue => <Tag key={issue.link} name={issue.name} title={t('memo.open.label')} open={() => void model.openIssue(issue.link)}>{issue.number}</Tag>)}
      </Fragment>)}
    </Inline>}
    {/* R3-05: three worded actions and the bin; 「在访达显示」 is on the list row's Options (with 移到废纸篓). */}
    <ActionRow label={t('memo.detail.label')} icons={2}>
      {editing
        ? <Button kind="primary" disabled={!dirty} onClick={() => void save()}>{t('action.save.action')}</Button>
        : <Button kind="primary" onClick={edit}>{t('memo.edit.action')}</Button>}
      {showing && <Button disabled={showing.text === open.note.text && showing.title === open.note.title} onClick={() => void restore()}>{t('memo.original.restore.action')}</Button>}
      <Button disabled={!open.note.audio} onClick={() => void retranscribe()}>{t('memo.retranscribe.action')}</Button>
      {editing && <Button onClick={() => void stopEditing()}>{t('memo.read.action')}</Button>}
      <CopyButton label={t('memo.copyMarkdown.action')} text={markdownOf(open.name)} />
      <DeleteButton label={t('memo.trash.action')} onClick={() => void trash()} />
    </ActionRow>
  </article> : <Moment inline label={t('memo.choose.title')} title={t('memo.choose.title')} sentence={t('memo.choose.hint', { count: memos.length })} />
  // The pane's pinned foot (ST-01 `detailFoot`), never scrolled away: unsaved edits, a change on disk, what just happened
  // and every error; then the player, which reading, editing and 「原文」 share. No recording and nothing to say, no foot.
  const status = open && !settings ? <>
    {dirty && <Notice>{t('memo.unsaved.status')}</Notice>}
    {stale && <Inline>
      <Notice tone="error">{t('memo.external.dirty.status')}</Notice>
      <Button onClick={() => void reread()}>{t('memo.external.reload.action')}</Button>
    </Inline>}
    <Notice>{message}</Notice>
    {!raising && <Notice tone="error">{issueNotice}</Notice>}
    {issueError && <Notice tone="error">{t('memo.issue.failed.error', { reason: issueError })}</Notice>}
  </> : null
  const saying = !!open && !settings && (dirty || stale || !!message || (!raising && !!issueNotice) || !!issueError)
  const foot = open && !settings && (open.note.audio || saying) ? <>
    {status}
    {open.note.audio && <MemoPlayerBar model={model} name={open.name} seconds={open.note.seconds} player={player ?? null} rate={memo?.player?.rate ?? 1} />}
  </> : undefined
  return <section aria-label={t('memo.title')}>
    {none
      ? <Moment inline label={t('memo.empty.title')} title={t('memo.empty.title')} sentence={t('memo.empty.hint')}>
        <Button kind="primary" size="default" onClick={() => void openSettings()}>{t('memo.settings.title')}</Button>
      </Moment>
      : <ListDetail detailOn="paper" list={list} detail={detail} detailFoot={foot} />}
    {access.help}
  </section>
}
