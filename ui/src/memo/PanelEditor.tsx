// Design MEMO-RICH R8: the note panel's text (the floating panel after 录音) is the app's own note editor. The panel
// stays native around it (title, tags, where to, buttons); this page is only the editor and talks to the panel.
// PADUI 8.1：面板调 `review(...)` 后，整理表单整张由网页画（标题、正文、标签、去向、取消 / 保存），手柄能走到每一项；
// 网页这时告诉面板 `padReady`，面板才接管手柄（surface 'memoPanel'）。面板没调 `review` 时还是只有正文。
import { useEffect, useMemo, useState } from 'react'
import { MarkdownEditor, type FileSource } from '../components/MarkdownEditor'
import { PadProvider } from '../pad/PadLayer'
import { listenWindow, type PadSender } from '../pad/protocol'
import { PanelForm, PanelIssueResult, PanelSound, type PanelFormMessage, type PanelIssue, type PanelReview } from './PanelForm'
import { t } from '../i18n'
import { Notice, SoundStrip } from '../blocks'

/** The panel's side: every message answers (a WebKit reply handler); `addFiles` answers the Markdown, or `error`. */
export type PanelMessage = { type: 'ready' } | { type: 'change'; text: string } | { type: 'addFiles'; source: FileSource }
  | { type: 'padReady'; ready: boolean } | { type: 'padCue' | 'padFocus' | 'padText' | 'padTrigger'; payload: Record<string, unknown> }
  | PanelFormMessage
export type PanelPost = (message: PanelMessage) => Promise<unknown>
/**
 * What the panel calls on the page: replace the text (a new recording), and put the cursor in it.
 * PADUI 8.1：`review` 交来一条要整理的录音（表单由网页画），`issue` 交来提 issue 的进展，`close` 面板收起。
 */
export interface PanelEditorHandle { set(text: string): void; focus(): void; review?(state: PanelReview): void; issue?(state: PanelIssue): void; close?(): void
  /** REC-LEVEL: the live strip while 录音 runs — new peak cells (0–127), seconds so far, still running; `reset` starts over.
   *  FIX-1208: `heading` is when the note was started (the panel's stamp); the card is in 光 and carries the dot and clock. */
  level?(state: PanelLevel): void
  /** A line under the page (听写中, a save that failed); empty takes it away. */
  hint?(text: string): void
  /** MP-01: the recording's whole shape (0–1, one every `shapeCell` seconds), read by the panel after `review`, for the sound card. */
  sound?(peaks: number[]): void }
export interface PanelLevel { seconds: number; add: number[]; live: boolean; reset?: boolean; heading?: string }
declare global { interface Window { __dsMemoEditor?: PanelEditorHandle } }

export function PanelEditor({ post }: { post: PanelPost }) {
  const [text, setText] = useState('')
  const [review, setReview] = useState<PanelReview | null>(null)
  const [issue, setIssue] = useState<PanelIssue | null>(null)
  const [serial, setSerial] = useState(0)
  const [shape, setShape] = useState<number[]>([])
  const [hint, setHint] = useState('')
  const [level, setLevel] = useState<{ peaks: number[]; seconds: number; live: boolean; heading?: string } | null>(null)
  useEffect(() => {
    window.__dsMemoEditor = {
      set: next => setText(next),
      // At the end, like the native text box it replaced: dictation goes on after what is there.
      focus: () => { const box = document.querySelector('textarea'); if (box) { box.focus(); box.setSelectionRange(box.value.length, box.value.length) } },
      review: state => { setText(state.text); setIssue(null); setReview(state); setSerial(value => value + 1); setShape([])
        // MP-01: the live card's cells stay — the card is kept once the recording is over (the strip above the bare editor goes).
        setLevel(previous => previous && { ...previous, live: false }) },
      sound: peaks => setShape(peaks.filter(peak => typeof peak === 'number')),
      issue: state => setIssue(state),
      hint: setHint,
      close: () => { setReview(null); setIssue(null); setLevel(null) },
      level: state => setLevel(previous => ({ peaks: [...(state.reset || !previous ? [] : previous.peaks), ...state.add.map(peak => peak / 127)], seconds: state.seconds, live: state.live, heading: state.heading ?? previous?.heading })),
    }
    void post({ type: 'ready' })
    return () => { delete window.__dsMemoEditor }
  }, [post])
  // 表单在的时候手柄归面板（PAD-NATIVE：网页说 padReady，面板才进界面模式）。
  const form = !!review
  useEffect(() => { void post({ type: 'padReady', ready: form }).catch(() => undefined) }, [form, post])   // 没升级的面板不认识，回错也不要紧
  const change = (next: string) => { setText(next); void post({ type: 'change', text: next }) }
  const addFiles = async (source: FileSource) => {
    const answer = await post({ type: 'addFiles', source }) as { markdown?: unknown } | null
    return Array.isArray(answer?.markdown) && answer.markdown.every(line => typeof line === 'string') ? answer.markdown as string[] : null
  }
  const sender = useMemo<PadSender>(() => ({
    cue: (cue, pan) => void post({ type: 'padCue', payload: { cue, pan: Math.max(-1, Math.min(1, Math.round(pan * 100) / 100)) } }).catch(() => undefined),
    focus: kind => void post({ type: 'padFocus', payload: { kind } }).catch(() => undefined),
    text: action => void post({ type: 'padText', payload: { action } }).catch(() => undefined),
    trigger: r2 => void post({ type: 'padTrigger', payload: { r2 } }).catch(() => undefined),
  }), [post])
  const listen = useMemo(() => listenWindow(), [])
  const strip = level && <SoundStrip className="memo-panel-level" label={t('sound.live.label')} peaks={level.peaks} seconds={level.seconds} live={level.live} heading={level.heading} tone="acid" />
  const said = hint && <div className="memo-panel-hint"><Notice>{hint}</Notice></div>
  if (!review) return <div className="memo-panel">{strip}<MarkdownEditor label={t('memo.body.label')} value={text} onChange={change} addFiles={addFiles} minHeight={0} />{said}</div>
  // MP-01: one sound card for the form and the issue's page (it keeps playing from one to the other).
  // The cells the live card had (10 ms each) when there are any; else the shape the panel read from the file.
  // Their length goes with them: the panel's own count is whole seconds and runs on a moment past the recording.
  const cells = level?.peaks.length ? level.peaks : null
  const sound = <PanelSound key={serial} peaks={cells ?? shape} cell={cells ? 0.01 : undefined} seconds={(cells && level?.seconds) || review.seconds} stamp={level?.heading ?? review.stamp} post={post} />
  // M2: the form is the controller's from the start: the focus and the keys on the footer show at once.
  return <PadProvider sender={sender} listen={listen} shown>
    <div className="memo-panel memo-panel--form" data-pad-page="memo-panel">
      {issue ? <PanelIssueResult issue={issue} sound={sound} post={post} />
        : <PanelForm key={serial} review={review} sound={sound} text={text} onText={change} addFiles={addFiles} post={post} />}
      {said}
    </div>
  </PadProvider>
}
