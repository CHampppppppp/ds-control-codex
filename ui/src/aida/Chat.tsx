// AIDA: the small chat with the user's own Agent, over the app in front. The window sends
// the whole state each time (`AidaFlow.push`), this page draws it and says what the user did. There is no hint text in
// it: the box has the keyboard, the controller's own keys type and edit in it, Return sends.
//
// UI-0.6.1: everything in it is reached with the controller. While the window has the keyboard it sends this page ✕ ○, the
// directions, Options and the right stick (`AidaKeys.swift`); every other key stays the user's own. In the box ✕ sends,
// ← → move the caret and go on past its ends, ↑ goes to the answers and the chat's menu; Options opens that menu from
// anywhere; ○ goes back to the box, and from the box it is Esc: the turn stops, else the window goes.
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from 'react'
import { ArrowUp, Repeat, Square } from 'lucide-react'
import { AddButton, Button, CopyButton, IconButton, Popover, RenameButton, TextField } from '../blocks'
import { previewHTML } from '../core/markdownPreview'
import { t } from '../i18n'
import { PadProvider, usePadCue, usePadHeard } from '../pad/PadLayer'
import { listenWindow, type PadKey, type PadSender } from '../pad/protocol'
import { islandLook } from '../pick/look'
import { currentTheme } from '../theme'
import { Companion } from './Companion'
import type { Mood } from './moods'

type Line = { me: boolean; text: string; failed: string }
export type AidaState = {
  open: boolean; shell: string; name: string; lines: Line[]
  /** `thinking`, `writing`, `dsctl`, `dive`, `command`; empty when no turn runs. */
  doing: string; writing: string
  /** What the body shows: what the turn is doing, then how it ended until something else begins. */
  mood: Mood
  /** The line whose text is on the clipboard, or -1. */
  copied: number
  chats: { id: string; name: string; current: boolean }[]
  agent: string; agents: string[]
}
const nothing: AidaState = { open: false, shell: '', name: '', lines: [], doing: '', writing: '', mood: '', copied: -1, chats: [], agent: '', agents: [] }
const agentName = (id: string) => t.has('cli.memo.tidy.agent', `${id}.name`) ? t.of('cli.memo.tidy.agent', `${id}.name`) : id

/** The last code block of an answer, else all of it: what its copy button takes (`AidaTurn.block`). */
export function copyOf(answer: string): string {
  let found: string | null = null, fence = '', lines: string[] = []
  for (const line of answer.split('\n')) {
    const text = line.trim()
    if (fence) { if (text.startsWith(fence) && /^`+$/.test(text)) { found = lines.join('\n'); fence = '' } else lines.push(line) }
    else if (text.startsWith('```')) { fence = /^`+/.exec(text)![0]; lines = [] }
  }
  return found || answer
}

const Answer = ({ text }: { text: string }) => <div className="aida-bubble" dangerouslySetInnerHTML={{ __html: previewHTML(text) }} />

type Post = (message: unknown) => Promise<unknown>

/** AIDA's window: the controller layer around the chat. The footer stays away, there is no hint text in this window. */
export function Chat({ post }: { post: Post }) {
  const sender = useMemo<PadSender>(() => {
    const send = (type: string, payload: object) => { void post({ type, payload }).catch(() => undefined) }
    return {
      cue: (cue, pan) => send('padCue', { cue, pan: Math.max(-1, Math.min(1, Math.round(pan * 100) / 100)) }),
      focus: kind => send('padFocus', { kind }),
      text: () => undefined,
    }
  }, [post])
  const listen = useMemo(() => listenWindow(), [])
  return <PadProvider sender={sender} listen={listen} shown bare><Talk post={post} /></PadProvider>
}

/** Scrolls the box to its caret: a caret moved by the page, unlike a typed or clicked one, is not followed. A textarea does
 *  not say where its caret stands, so the text is laid out once more beside it. */
function showCaret(box: HTMLTextAreaElement, at: number) {
  if (box.scrollHeight <= box.clientHeight) return
  const copy = document.createElement('div'), mark = document.createElement('span'), { font, lineHeight, letterSpacing } = getComputedStyle(box)
  Object.assign(copy.style, { position: 'absolute', top: '0', visibility: 'hidden', width: `${box.clientWidth}px`, whiteSpace: 'pre-wrap', overflowWrap: 'break-word', font, lineHeight, letterSpacing })
  const next = String.fromCodePoint(box.value.codePointAt(at) ?? 0x200b)
  mark.textContent = next
  copy.append(box.value.slice(0, at), mark, box.value.slice(at + next.length))
  box.parentElement!.append(copy)
  const line = parseFloat(lineHeight), top = mark.offsetTop
  copy.remove()
  if (top < box.scrollTop) box.scrollTop = top
  else if (top + line > box.scrollTop + box.clientHeight) box.scrollTop = top + line - box.clientHeight
}

/** Moves the caret one character or one line; false when it is at that end already. */
function moveCaret(box: HTMLTextAreaElement, direction: PadKey): boolean {
  const back = direction === 'left' || direction === 'up', { selectionStart: from, selectionEnd: to, value } = box
  if (back ? to === 0 : from === value.length) return false
  if (direction === 'up' || direction === 'down') {
    // One line of text has no line above or below: straight on to what stands there.
    const style = getComputedStyle(box)
    if (box.scrollHeight < parseFloat(style.lineHeight) * 2) return false
  }
  window.getSelection()?.modify('move', back ? 'backward' : 'forward', direction === 'left' || direction === 'right' ? 'character' : 'line')
  if (box.selectionStart === from && box.selectionEnd === to) return false
  showCaret(box, back ? box.selectionStart : box.selectionEnd)
  return true
}

function Talk({ post }: { post: Post }) {
  const [state, setState] = useState(nothing)
  const [text, setText] = useState('')
  const [naming, setNaming] = useState(false)
  const [listening, setListening] = useState(false)
  /** On its way into the step strip and there (`in`), or back out of it; the window's own way goes with it (PanelPage.swift `fold`). */
  const [fold, setFold] = useState<'' | 'in' | 'out'>('')
  const box = useRef<HTMLTextAreaElement>(null), log = useRef<HTMLDivElement>(null), menu = useRef<HTMLDivElement>(null)
  /** The light bar's colour in the user's hands now (`#rrggbb`), up to 25 times a second; empty: the theme's. */
  const light = useRef('')
  const focus = useCallback(() => box.current?.focus({ preventScroll: true }), [])
  useEffect(() => {
    const page = window as unknown as { __dsAida?: { update(state: AidaState): void; focus(): void; light(color: string): void; listen(on: boolean): void; fold(way: '' | 'in' | 'out'): void; draft(): string; restore(text: string): void } }
    page.__dsAida = { update: setState, focus, light: color => { light.current = color }, listen: setListening,
      fold: setFold, draft: () => box.current?.value ?? '', restore: setText }
    void post({ type: 'ready' })
    void post({ type: 'padReady', payload: { ready: true } }).catch(() => undefined)
    return () => { delete page.__dsAida }
  }, [post, focus])
  // The shell stands there again when the way is over, also when nothing was drawn of it.
  useEffect(() => { if (fold !== 'out') return; const over = setTimeout(() => setFold(''), 600); return () => clearTimeout(over) }, [fold])
  const cue = usePadCue(), heard = usePadHeard()

  const busy = !!state.doing
  /** `sent`, `closed` and `copied` have a voice-coil event of the window's own: the controller layer adds none. */
  const say = (type: string, more: object = {}) => { if (type === 'send' || type === 'close' || type === 'copied') heard(); void post({ type, ...more }) }
  const send = () => { if (busy || !text.trim()) return false; say('send', { text }); setText(''); return true }
  const choose = (then: () => void) => { menu.current?.querySelector('details')?.removeAttribute('open'); then() }

  // Esc that nothing smaller took (the menu and the name take their own): the turn stops, else the window goes.
  const escape = useRef(() => {}); escape.current = () => say(busy ? 'stop' : 'close')
  useEffect(() => {
    const typing = (event: KeyboardEvent) => event.isComposing || event.keyCode === 229
    // Kept from the window itself, which would close on it.
    const keep = (event: KeyboardEvent) => { if (event.key === 'Escape' && !typing(event)) event.preventDefault() }
    const last = (event: KeyboardEvent) => { if (event.key === 'Escape' && !typing(event)) escape.current() }
    window.addEventListener('keydown', keep, true); window.addEventListener('keydown', last)
    return () => { window.removeEventListener('keydown', keep, true); window.removeEventListener('keydown', last) }
  }, [])
  // The controller in the box (a widget: it takes the keys it wants first, `engine.handle`).
  const key = useRef((_: PadKey): boolean => false)
  key.current = pressed => {
    if (pressed === 'confirm') { if (!send()) cue('deny'); return true }
    if (pressed === 'back') { if (busy) cue('close'); escape.current(); return true }
    if ((pressed === 'left' || pressed === 'right' || pressed === 'up' || pressed === 'down') && box.current && moveCaret(box.current, pressed)) { cue('detent'); return true }
    return false
  }
  useEffect(() => {
    const element = box.current
    if (!element) return
    const press = (event: Event) => { if (key.current((event as CustomEvent<{ key: PadKey }>).detail.key)) event.preventDefault() }
    element.addEventListener('padkey', press)
    return () => element.removeEventListener('padkey', press)
  }, [])
  // Options, wherever the focus is: the chat's menu, or away with it.
  const root = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const element = root.current
    if (!element) return
    const open = (event: Event) => { const head = menu.current?.querySelector('summary'); if (head) { event.preventDefault(); head.click() } }
    element.addEventListener('padoptions', open)
    return () => element.removeEventListener('padoptions', open)
  }, [])
  // The newest line stays in view, unless the user has gone back up to read; the box grows with its text, to four lines.
  const atEnd = useRef(true), count = useRef(0)
  useLayoutEffect(() => {
    const element = log.current
    if (!element) return
    if (state.lines.length !== count.current) { count.current = state.lines.length; atEnd.current = true }
    if (atEnd.current) element.scrollTop = element.scrollHeight
  }, [state.lines, state.writing, state.doing, text])
  useLayoutEffect(() => { const element = box.current; if (element) { element.style.height = 'auto'; element.style.height = `${element.scrollHeight}px` } }, [text])

  const reason = (line: Line) => {
    const id = line.failed === 'stopped' ? 'stopped.status' : `${line.failed}.error`
    return t.of('aida.failed', t.has('aida.failed', id) ? id : 'other.error', { agent: agentName(state.agent) })
  }
  const others = state.agents.filter(id => id !== state.agent)
  const name = state.name || t('aida.chat.new.label')
  return <div className="aida ds-stage" ref={root} data-pad-keyboard="own" data-pad-options="" data-away={!state.open || undefined} data-fold={fold || undefined}>
    {fold !== '' && <div className="aida-fold" data-fold={fold} style={{ '--island': islandLook(currentTheme(), []).fill } as CSSProperties} onAnimationEnd={() => { if (fold === 'out') setFold('') }} />}
    <main className="aida-shell" data-pad-page="aida">
      <header className="aida-head" ref={menu}>
        <Popover hang label={t('aida.chat.menu.label')} head={<span className="aida-name">{name}</span>}
          naming={naming && <TextField look="title" label={t('aida.chat.rename.label')} value={state.name} maxLength={40} openEditing
            onCommit={next => say('rename', { text: next })} onEnd={() => { setNaming(false); setTimeout(focus) }} />}>
          <AddButton kind="quiet" onClick={() => choose(() => { say('new'); focus() })}>{t('aida.chat.new.label')}</AddButton>
          {others.map(other => <Button key={other} kind="quiet" icon={<Repeat size={14} aria-hidden="true" />} onClick={() => choose(() => { say('agent', { text: other }); focus() })}>{t('aida.agent.switch.action', { agent: agentName(other) })}</Button>)}
          {state.name && <div className="aida-current"><span>{state.name}</span><RenameButton of={state.name} onClick={() => choose(() => setNaming(true))} /></div>}
          {state.chats.filter(chat => !chat.current && chat.name).map(chat =>
            <Button key={chat.id} kind="quiet" className="aida-recent" onClick={() => choose(() => { say('open', { text: chat.id }); focus() })}><span>{chat.name}</span></Button>)}
        </Popover>
      </header>
      <div className="aida-log" ref={log} aria-live="polite" data-pad-scroll="" onScroll={event => { const at = event.currentTarget; atEnd.current = at.scrollHeight - at.clientHeight - at.scrollTop < 24 }}>
        {state.lines.map((line, at) => line.me
          ? <p key={at} className="aida-bubble" data-me="">{line.text}</p>
          : <div key={at} className="aida-answer">
            {line.text && (!line.failed || line.failed === 'stopped') && <Answer text={line.text} />}
            {line.failed ? <p className="aida-note" data-failed={line.failed === 'stopped' ? undefined : ''} title={line.failed === 'stopped' ? undefined : line.text}>{reason(line)}</p>
              : <CopyButton text={copyOf(line.text)} held={state.copied === at} quiet onClick={() => { say('copied', { line: at }); focus() }} />}
          </div>)}
        {busy && state.writing && <div className="aida-answer"><Answer text={state.writing} /></div>}
        {busy && <p className="aida-note">{t.of('aida.doing', `${state.doing}.status`)}</p>}
      </div>
      <div className="aida-ask" data-pad-frame="">
        {/* `data-pad-back`: ○ anywhere else in the window presses it, and is back in the box. */}
        <textarea ref={box} rows={1} data-pad-widget="" data-pad-back="" onClick={focus} aria-label={t('aida.input.label')} value={text} onChange={event => setText(event.currentTarget.value)}
          onKeyDown={event => {
            if (event.key !== 'Enter' || event.shiftKey || event.nativeEvent.isComposing || event.keyCode === 229) return
            event.preventDefault(); send()
          }} />
        {(busy || text.trim()) && <IconButton round filled="line" label={t(busy ? 'aida.stop.action' : 'aida.send.action')}
          icon={busy ? <Square size={12} fill="currentColor" aria-hidden="true" /> : <ArrowUp size={18} aria-hidden="true" />}
          onClick={() => { if (busy) say('stop'); else send(); focus() }} />}
      </div>
    </main>
    <Companion open={state.open} mood={listening ? 'listening' : state.mood} shell={state.shell} light={light} />
  </div>
}
