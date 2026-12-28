// TASTE-208 · 时刻 (design.md §3.6, principle 5): one thing on the whole screen — a warning, a confirmation, an empty
// state, a success. Steps → a big title → one sentence → a picture → one action, all centred. A warning (`danger`) is
// the whole screen in 警 with a hazard stripe at the top and bottom; anything else is the paper.
//
// It is a modal <dialog> like `Drawer` (the pad engine, Esc / ○ and the top layer treat it the same): `role` is
// `alertdialog` for a warning, its name is `label`, Esc / ○ calls `onClose`. `inline` puts it in the page flow instead
// (the showcase, an empty page); `compact` is the same moment small enough for an empty list inside a card (TASTE-521).
import { createPortal } from 'react-dom'
import { useEffect, useId, useRef, useSyncExternalStore, type ReactNode, type RefObject } from 'react'
import { currentTheme, subscribeTheme } from '../theme/current'
import { lean } from '../theme/model'
import { useMomentCue } from '../pad/cues'
import './moment.css'

export interface MomentStep {
  /** The step in words, as one string (「警告 1/3」); it is announced. */
  label: string
  step: number
  total: number
}

export interface MomentProps {
  /** Its accessible name. */
  label: string
  onClose?: () => void
  /** `danger`: a warning against something risky. */
  tone?: 'danger'
  step?: MomentStep | null
  /** The big title, at most 8 characters. */
  title?: ReactNode
  /** One sentence, at most 24 characters. */
  sentence?: ReactNode
  /** TASTE-902: the picture, big and centred between the sentence and the action (a key, an icon). Decoration only:
   *  the sentence says what it shows. */
  picture?: ReactNode
  /** The picture (when it is not `picture`), and under it the one action. */
  children?: ReactNode
  /** A quiet line at the very bottom (what 取消 does). */
  note?: ReactNode
  /** In the page flow, not a modal over the window. */
  inline?: boolean
  /** TASTE-521: an empty list inside a card — in the page flow (implies `inline`), no minimum height, a smaller title. */
  compact?: boolean
  /** The control that has the focus when it opens; default: the first one. */
  initialFocus?: string | RefObject<HTMLElement | null>
}

/** The hazard stripe: bars in the moment's ink, leaning as the theme's slab does, drawn as a pattern (no gradients
 *  in this app). */
function Hazard() {
  const id = `b-hazard-${useId().replace(/[^a-zA-Z0-9_-]/g, '')}`
  const theme = useSyncExternalStore(subscribeTheme, currentTheme, currentTheme)
  const slope = lean(theme.angle).l
  return <svg className="b-moment-hazard" aria-hidden="true" focusable="false">
    <defs><pattern id={id} width="36" height="26" patternUnits="userSpaceOnUse" patternTransform={`matrix(1 0 ${(-slope).toFixed(4)} 1 0 0)`}>
      <rect width="18" height="26" fill="currentColor" />
    </pattern></defs>
    <rect width="100%" height="100%" fill={`url(#${id})`} />
  </svg>
}

function Steps({ step }: { step: MomentStep }) {
  return <div className="b-moment-steps" role="alert">
    <span>{step.label}</span>
    <span className="b-moment-bars" aria-hidden="true">
      {Array.from({ length: step.total }, (_, index) => <i key={index} data-on={index < step.step || undefined} />)}
    </span>
  </div>
}

export function Moment({ label, onClose, tone, step, title, sentence, picture, children, note, inline: inlineProp, compact, initialFocus }: MomentProps) {
  const inline = inlineProp || compact
  const ref = useRef<HTMLDialogElement>(null)
  useMomentCue(!inline)   // TASTE-406: the moment's entrance has its cue
  useEffect(() => {
    const dialog = ref.current
    if (!dialog || inline) return
    if (!dialog.open) dialog.showModal()
    const target = typeof initialFocus === 'string' ? dialog.querySelector<HTMLElement>(initialFocus) : initialFocus?.current
    target?.focus({ preventScroll: true })
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- only when it opens
  const body = <>
    {tone === 'danger' && <Hazard />}
    <div className="b-moment-body">
      {step && <Steps step={step} />}
      {title && <h2 className="b-moment-title">{title}</h2>}
      {sentence && <p className="b-moment-sentence">{sentence}</p>}
      {picture && <div className="b-moment-picture" aria-hidden="true">{picture}</div>}
      {children}
    </div>
    {note && <p className="b-moment-note">{note}</p>}
    {tone === 'danger' && <Hazard />}
  </>
  const role = tone === 'danger' ? 'alertdialog' : undefined
  if (inline) return <section className="b-moment" data-inline="" data-compact={compact ? '' : undefined} data-tone={tone} role={role} aria-label={label}>{body}</section>
  // On the body (TASTE-511): a moment opened from a part of the page that is hidden while a layer is in (设置 › 通用's
  // backups → 恢复) would not show inside it. React's events still go through the tree it was opened from.
  return createPortal(<dialog ref={ref} className="b-moment" data-tone={tone} role={role} aria-label={label}
    onCancel={event => { event.preventDefault(); onClose?.() }}>{body}</dialog>, document.body)
}
