// TASTE-209 · 编辑抽屉（design.md §3.3「每个弹窗归到时刻或编辑抽屉」，§3.6 总览图「回车，右边滑出墨色的编辑抽屉」）。
//
// A layer that slides in from the right to change the few things of one item (a key, a slot, a reminder). Inside are
// option rows (TASTE-204). Its left edge leans like the slab's left edge, so it follows the theme's shape and angle.
//   • It is a modal `<dialog>`: the controller stays inside it, ○ and Esc close it (the pad engine sends `cancel`).
//   • Closing puts the focus back where it was when the drawer opened.
//   • A drawer can open another one inside (a step deeper): the deeper one shows 「‹ <the one below>」 at the top, and
//     ○ / Esc / that button go back one layer at a time.
//   • 300ms in, faster out (design.md §3.4 动); a voice-coil cue with each (`open` on the right, `close`).
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react'
import { ChevronLeft } from 'lucide-react'
import { motionCues } from '../pad/cues'
import { usePadCue } from '../pad/PadLayer'
import { t } from '../i18n'
import { Button } from './buttons'
import { useHelp, type HelpTopic } from './help'
import scale from '../theme/scale.json'
import './drawer.css'

/** How long the way out takes: faster than the way in (the page-turn time). */
export const drawerOut = Math.round(scale.motion.page * 0.6)

export function Drawer({ title, label, onClose, back, wide, initialFocus, closeAction, help, children }: {
  /** What is being edited (「叉键」, 「喝水」): the drawer's heading. */
  title: string
  /** Its name for a screen reader and the agent when the short heading needs the context (「叉键 选择物理键」). Default: `title`. */
  label?: string
  /** Called once the drawer has slid out. */
  onClose: () => void
  /** A deeper layer: the title of the drawer below it, shown as the way back. */
  back?: string
  /** A workbench rather than a few rows (the Mac keyboard, a library): twice as wide (TASTE-520). */
  wide?: boolean
  /** The control that has the focus when it opens: a selector inside the drawer, or a ref. Default: the first control. */
  initialFocus?: string | RefObject<HTMLElement | null>
  /** TASTE help layer: a drawer that only says something ends in one button that closes it (「知道了」). */
  closeAction?: string
  /** The help of what this drawer edits: one layer above it (Options in it, or the ? by its title). */
  help?: HelpTopic
  children: ReactNode
}) {
  const helping = useHelp<HTMLDialogElement>(help, title, title)
  const ref = helping.ref
  const cue = usePadCue()
  const [closing, setClosing] = useState(false)
  const opener = useRef<HTMLElement | null>(null)
  const done = useRef(onClose); done.current = onClose

  useLayoutEffect(() => {
    const dialog = ref.current
    if (!dialog) return
    opener.current = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (!dialog.open) { if (typeof dialog.showModal === 'function') dialog.showModal(); else dialog.setAttribute('open', '') }
    const chosen = typeof initialFocus === 'string' ? dialog.querySelector<HTMLElement>(initialFocus) : initialFocus?.current
    ;(chosen ?? dialog.querySelector<HTMLElement>('.b-drawer-body :is(button, [tabindex="0"], input, select, textarea):not([disabled])'))?.focus({ preventScroll: true })
    cue(motionCues.drawerIn.cue, 0.6)
    const back = opener.current
    // Put the focus back where it was, once this layer is gone.
    return () => { if (back?.isConnected) back.focus({ preventScroll: true }) }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- only when it opens

  /** Slide out, then tell the page. `cued`: the engine already played `close` (○ / Esc from the controller layer). */
  const close = (cued: boolean) => {
    if (closing) return
    if (!cued) cue(motionCues.drawerOut.cue, 0.6)
    setClosing(true)
  }
  useEffect(() => {
    if (!closing) return
    const reduce = document.documentElement.dataset.degrade?.split(' ').includes('reduced') || window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    const id = setTimeout(() => done.current(), reduce ? 0 : drawerOut)
    return () => clearTimeout(id)
  }, [closing])

  return <dialog ref={ref} {...helping.attrs} className="b-drawer" data-pad-close-cue={motionCues.drawerOut.cue} aria-label={label ?? title} data-closing={closing || undefined} data-depth={back ? 'deeper' : undefined} data-wide={wide || undefined}
    // Only this layer: a deeper drawer's `cancel` reaches this one too through the React tree.
    onCancel={event => { event.preventDefault(); if (event.target === event.currentTarget) close(true) }}
    onClick={event => { if (event.target === event.currentTarget) close(false) }}>
    {/* FIX-1207 #2: the shadow lives on this wrapper, not on the <dialog>. A filter on the dialog makes it the box that
        position: fixed is measured from, and the bottom bar (moved into the top dialog by PadLayer's OnTop) then only
        ran under the drawer, leaving the page showing at the window's lower left. */}
    <div className="b-drawer-lift"><div className="b-drawer-panel">
      {back && <button type="button" className="b-drawer-back" aria-label={t('drawer.back.label', { name: back })} onClick={() => close(false)}>
        <ChevronLeft size={17} aria-hidden="true" /><span>{back}</span>
      </button>}
      <h2 className="b-drawer-title">{title}{helping.button}</h2>
      <div className="b-drawer-body" data-surface="drawer">{children}</div>
      {helping.layer}
      {closeAction && <Button kind="primary" className="b-drawer-done" onClick={() => close(false)}>{closeAction}</Button>}
    </div></div>
  </dialog>
}
