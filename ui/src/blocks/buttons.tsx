// UNIFY · 按钮（docs/ui-rules.md §积木 › 按钮）：主 / 次按钮，图标按钮。删除 = 红色垃圾桶，重命名 = 铅笔，
// 新建 = 加号 + 字，更多 = …，帮助 = 问号，复制 = 剪贴板。只有图标的按钮必须有名字：悬停、焦点都显示。
// 作用在一样东西上的（of），提示只写动作，东西就在旁边；读屏名称带上它。
import { forwardRef, useCallback, useEffect, useRef, useState, type MouseEvent, type ReactNode, type Ref } from 'react'
import { Check, CircleHelp, Clipboard, MoreHorizontal, Pencil, Plus, Trash2 } from 'lucide-react'
import { Button as BaseButton, type ButtonProps as BaseProps } from '../components/ui/button'
import { KeyGlyph } from '../components/input-icons/KeyGlyph'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'

export type ButtonProps = Omit<BaseProps, 'variant' | 'size' | 'asChild' | 'aria-pressed'> & {
  /** `primary`: the one main action of a card or page. `danger`: a labelled button that destroys something (the answer of a discard dialog). */
  kind?: 'primary' | 'secondary' | 'quiet' | 'danger'
  /** `lg`: the one big step of a guided page (the next lesson). */
  size?: 'default' | 'sm' | 'lg'
  icon?: ReactNode
  /** A button that shows a state (a filter that is on, a recording that runs): sets `aria-pressed` and the pressed look. */
  pressed?: boolean
  /** A pill: only away, on something laid over another app (the memo panel, design.md §3.17 第一问). At home a button
   *  with words is straight (SHAPE-03). */
  round?: boolean
  /** TB-03: filled with 光, the one action of a page that must be found (工坊 › 主题's 保存). */
  lit?: boolean
  /** One of a menu's choices, one under another (the first-run guide): as wide as the menu, and the one in focus shows the key that takes it. */
  choice?: boolean
}
const variants = { primary: 'default', secondary: 'outline', quiet: 'ghost', danger: 'destructive' } as const
export const Button = forwardRef<HTMLButtonElement, ButtonProps>(({ kind = 'secondary', size = 'sm', icon, pressed, round, lit, choice, children, type = 'button', ...props }, ref) =>
  <BaseButton ref={ref} type={type} variant={variants[kind]} size={size} aria-pressed={pressed} data-round={round || undefined} data-lit={lit || undefined} data-choice={choice || undefined} {...props}>{icon}{children}{choice && <span className="b-choice-key"><KeyGlyph glyph="confirm" /></span>}</BaseButton>)
Button.displayName = 'Button'

export type IconButtonProps = Omit<BaseProps, 'variant' | 'size' | 'asChild' | 'aria-label' | 'title' | 'children'> & {
  /** Shown on hover and focus, and read by assistive technology. */
  label: string
  /** What the tooltip says when that is less than the name (`Named`: 「重命名」 for 「重命名 喝水」). */
  tip?: string
  /** After the name in the tooltip only (a keyboard shortcut: 「播放（空格）」). The accessible name stays `label`. */
  hint?: string
  icon: ReactNode
  tone?: 'plain' | 'danger'
  outlined?: boolean
  /** The one primary round button of a bar (the player's play button): accent fill, larger. The icon is 20px and solid;
   *  with `line` it keeps the size and fill it was given (AIDA's arrow, which a fill turns into a triangle). */
  filled?: boolean | 'line'
  /** TB-03: a circle (a round knob, design.md §3.17 第二问). Buttons with words are straight (SHAPE-03: a pill is only a switch at home). */
  round?: boolean
}
export const IconButton = forwardRef<HTMLButtonElement, IconButtonProps>(({ label, tip = label, hint, icon, tone = 'plain', outlined, filled, round, className, type = 'button', ...props }, ref) =>
  <BaseButton ref={ref} type={type} variant={outlined ? 'outline' : 'ghost'} size="icon" aria-label={label} data-tip={hint ? t('button.tip.label', { name: tip, hint }) : tip} data-tone={tone}
    data-filled={filled === 'line' ? 'line' : filled || undefined} data-round={round || undefined} className={`b-icon ${className ?? ''}`} {...props}>{icon}</BaseButton>)
IconButton.displayName = 'IconButton'

type Named = Omit<IconButtonProps, 'icon' | 'tone' | 'label' | 'tip'> & { /** What it acts on (「喝水」): the name becomes 「删除 喝水」, the tooltip stays 「删除」. */ of?: string; label?: string; ref?: Ref<HTMLButtonElement> }
const named = (action: string, of?: string, label?: string) => label ? { label } : { label: of ? `${action} ${of}` : action, tip: action }
/** Every delete in the app. */
export const DeleteButton = ({ of, label, ...props }: Named) => <IconButton {...props} {...named(t('action.delete.action'), of, label)} tone="danger" icon={<Trash2 size={15} aria-hidden="true" />} />
/** The bin itself, red: for a delete entry in a menu (`RowOptions`) or beside words on a button. A lone delete button is `DeleteButton`. */
export const DeleteIcon = ({ size = 14 }: { size?: number }) => <Trash2 size={size} aria-hidden="true" className="b-delete-icon" />
/** Every rename in the app. */
export const RenameButton = ({ of, label, ...props }: Named) => <IconButton {...props} {...named(t('action.rename.action'), of, label)} icon={<Pencil size={15} aria-hidden="true" />} />
/** Further actions of a row or card. */
export const MoreButton = ({ of, label, ...props }: Named) => <IconButton {...props} {...named(t('action.more.action'), of, label)} icon={<MoreHorizontal size={15} aria-hidden="true" />} />
/** Every help: opens the help layer of what it sits on (`HelpLayer`). */
export const HelpButton = ({ of, label, ...props }: Named) => <IconButton {...props} {...named(t('help.open.action'), of, label)} icon={<CircleHelp size={15} aria-hidden="true" />} />
/** Every 「新建 …」: a plus and the words. */
export const AddButton = ({ children, ...props }: Omit<ButtonProps, 'icon'>) => <Button {...props} icon={<Plus size={14} aria-hidden="true" />}>{children}</Button>

/** Puts `text` on the clipboard: the page's clipboard first, else a hidden field and the copy command. */
async function putOnClipboard(text: string): Promise<boolean> {
  try { if (navigator.clipboard?.writeText) { await navigator.clipboard.writeText(text); return true } } catch { /* fall through */ }
  const field = document.createElement('textarea')
  field.value = text; field.setAttribute('readonly', ''); field.style.position = 'fixed'; field.style.opacity = '0'
  document.body.append(field); field.select()
  try { return document.execCommand('copy') } catch { return false } finally { field.remove() }
}
/** What a copy puts on the clipboard: the text, or (MP-02) a function that fetches it when pressed (null: nothing to copy). */
export type CopyText = string | (() => Promise<string | null>)
/** Text fetched on press: a clipboard item that waits for it keeps the press's permission (WebKit refuses a write after
 *  an await); without one, the text is awaited and then written as usual. */
async function copyText(text: CopyText): Promise<boolean> {
  if (typeof text === 'string') return putOnClipboard(text)
  const fetched = text()
  if (typeof ClipboardItem !== 'undefined' && navigator.clipboard?.write) {
    try {
      await navigator.clipboard.write([new ClipboardItem({ 'text/plain': fetched.then(value => {
        if (value === null) throw new Error('nothing to copy')
        return new Blob([value], { type: 'text/plain' })
      }) })])
      return true
    } catch { /* fall through */ }
  }
  const value = await fetched
  return value !== null && putOnClipboard(value)
}
/** Copies with the voice-coil cue of every copy (detent, or deny when the clipboard refuses); answers whether it worked.
 *  `CopyButton` uses it; anything else that copies (an Options item, say) uses it too and says 「已复制」 its own way. */
export function useCopy(quiet = false): (text: CopyText) => Promise<boolean> {
  const cue = usePadCue()
  return useCallback(async (text: CopyText) => { const done = await copyText(text); if (!done || !quiet) cue(done ? 'detent' : 'deny'); return done }, [cue, quiet])
}
/** How long the tick stays after a copy. */
export const copiedFor = 1600
/**
 * ACK-COPY · every copy in the app: a small clipboard. On press it copies `text`, plays a detent on the voice coil and
 * shows a tick (「已复制」) for a moment; when the clipboard refuses, a deny cue and 「没能复制」 instead.
 * `text` may be a function that fetches it on press (MP-02: a note's whole file, unsaved edits included).
 * `held`: this text is what the clipboard holds (AIDA put it there): the tick stays.
 * `quiet`: the window plays its own event for the copy (AIDA's `aida-copied`), so the button adds no detent.
 * `show`: the text itself before it, on one line (cut with … when narrow; the whole of it on hover), so a long address
 * and its clipboard never part (only for a string).
 * `worded`: a button with the word 「复制」, for a copy that is what its row is for.
 */
export const CopyButton = ({ text, show, held, quiet, worded, of, label, onClick, ...props }: Named & { text: CopyText; show?: boolean; held?: boolean; quiet?: boolean; worded?: boolean }) => {
  const copy = useCopy(quiet)
  const [shown, setState] = useState<'idle' | 'copied' | 'failed'>('idle')
  const state = shown === 'idle' && held ? 'copied' : shown
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  useEffect(() => () => clearTimeout(timer.current), [])
  const name = state === 'copied' ? { label: t('action.copied.status') } : state === 'failed' ? { label: t('action.copy.failed.error') } : named(t('action.copy.action'), of, label)
  const icon = state === 'copied' ? <Check size={15} aria-hidden="true" /> : <Clipboard size={15} aria-hidden="true" />
  const press = (event: MouseEvent<HTMLButtonElement>) => {
    onClick?.(event)
    void copy(text).then(done => {
      setState(done ? 'copied' : 'failed')
      clearTimeout(timer.current); timer.current = setTimeout(() => setState('idle'), copiedFor)
    })
  }
  if (worded) return <Button icon={icon} aria-label={name.label} data-state={state === 'idle' ? undefined : state} disabled={props.disabled} onClick={press}>{state === 'copied' ? t('action.copied.status') : t('action.copy.action')}</Button>
  const button = <IconButton {...props} {...name} data-state={state === 'idle' ? undefined : state} icon={icon} onClick={press} />
  return show && typeof text === 'string' ? <span className="b-copy"><span className="b-copy-text" title={text}>{text}</span>{button}</span> : button
}
