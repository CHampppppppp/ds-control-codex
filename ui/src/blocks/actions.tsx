// R3-05 · 动作排 (design.md §3.13 G): the main actions of a detail area, a drawer or a scene page's side column, in one
// row fixed to the bottom of the area that scrolls. The content scrolls above it; it never slides half under the bottom
// bar. When content runs under it, a shadow (the --lift-1 level, cast upward) parts the two.
//
// At most three actions with words and one icon action (the shared red bin, a pencil). The primary one is the slab's
// slice; on the slab it is the slab's ink, reversed (refit.css). It walks like any row of buttons: ← → along it, and down
// from the last row of the content lands on its first action.
import { Children, Fragment, isValidElement, useEffect, useRef, useState, type ReactNode } from 'react'
import { IconButton } from './buttons'
import { slabOf } from './Slab'
import './actions.css'

export const maxWorded = 3
export const maxIcons = 1

/** How many worded and icon actions a row holds (an `IconButton` and the blocks made from it count as icons). */
export function countActions(children: ReactNode): { worded: number; icons: number } {
  let worded = 0, icons = 0
  Children.forEach(children, child => {
    if (!isValidElement(child)) return
    if (child.type === Fragment) { const inner = countActions((child.props as { children?: ReactNode }).children); worded += inner.worded; icons += inner.icons; return }
    const type = child.type as { displayName?: string; name?: string }
    const name = type === IconButton ? 'IconButton' : type?.displayName ?? type?.name ?? ''
    if (/(Icon|Delete|Rename|More|Help|Copy)Button$/.test(name) || type === IconButton) icons++
    else worded++
  })
  return { worded, icons }
}

/** The scroll box a sticky row sits in: the nearest ancestor that scrolls, or the page. */
const scroller = (element: HTMLElement): HTMLElement | null => {
  for (let node = element.parentElement; node; node = node.parentElement) {
    const { overflowY } = getComputedStyle(node)
    if (/(auto|scroll)/.test(overflowY)) return node
  }
  return null
}

/** `icons`: more icon actions than the one, where the design names them (随手记: copy beside the bin, §3.16 #9). */
export function ActionRow({ children, label, icons: allowed = maxIcons, spread }: { children: ReactNode; label?: string; icons?: number
  /** ST-01 (STAGE 编辑画布): the first action at the row's start, the rest at its end (重置选区 … 用于提醒). Counted as before. */
  spread?: boolean }) {
  const row = useRef<HTMLDivElement>(null), end = useRef<HTMLSpanElement>(null)
  const [under, setUnder] = useState(false)
  if (import.meta.env.DEV) {
    const { worded, icons } = countActions(children)
    if (worded > maxWorded || icons > allowed) console.error(`ActionRow: at most ${maxWorded} actions with words and ${allowed} icon action (design.md §3.13 G); got ${worded} + ${icons}`)
  }
  // Content runs under the row while the row's natural place (the marker right after it) is below the scroll box.
  useEffect(() => {
    const marker = end.current, element = row.current
    if (!marker || !element || typeof IntersectionObserver === 'undefined') return
    const box = scroller(element)
    const watch = new IntersectionObserver(([entry]) => setUnder(!entry.isIntersecting), { root: box, threshold: 1 })
    watch.observe(marker)
    // SHAPE-FIX (§3.17 斜的纪律 4): on the slab the row's backing wears the slab's scan lines (全息, actions.css); they start
    // where the slab's do, so the row's backing and the slab around it are one face.
    const slab = slabOf(element)
    // UI-0.6.1: a control the focus walks to is scrolled clear of the row, not to the edge behind it.
    const scrolls = box ?? document.documentElement
    const align = () => {
      scrolls.style.setProperty('scroll-padding-bottom', `${element.offsetHeight}px`)
      if (slab) element.style.setProperty('--b-scan-y', `${(slab.getBoundingClientRect().top - element.getBoundingClientRect().top).toFixed(1)}px`)
    }
    align()
    const sizes = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(align)
    sizes?.observe(element)
    box?.addEventListener('scroll', align, { passive: true })
    window.addEventListener('resize', align)
    return () => { scrolls.style.removeProperty('scroll-padding-bottom'); watch.disconnect(); sizes?.disconnect(); box?.removeEventListener('scroll', align); window.removeEventListener('resize', align) }
  }, [])
  return <>
    <div ref={row} className="b-action-row" role="group" aria-label={label} data-under={under || undefined} data-spread={spread || undefined}>{children}</div>
    <span ref={end} className="b-action-row-end" aria-hidden="true" />
  </>
}
