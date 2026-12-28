// TASTE-203 · 切片和焦点。Every small piece (tab, button, mark, focus chip) is cut by the same four corner factors on the
// root (`--cut-tl` …, from the theme's shape and angle, TASTE-102). A cut is a share of the piece's own height, so each
// piece reports its height as `--slice-h`. The focus is 光 in the control's own outline (SHAPE-05): a fill or a ring
// (`focusForm`), with 「焦点自动描边」 (the theme's `focus-line`) when 光 is too close to 底 or the slab. Controller and mouse share it.
import { forwardRef, type HTMLAttributes, type ReactNode } from 'react'

/** Keeps `--slice-h` on `element` equal to its height. Returns the cleanup. */
export function trackSliceHeight(element: HTMLElement): () => void {
  const measure = () => element.style.setProperty('--slice-h', `${element.offsetHeight}px`)
  measure()
  const watch = new ResizeObserver(measure)
  watch.observe(element)
  return () => { watch.disconnect(); element.style.removeProperty('--slice-h') }
}

/** The name of an icon button beside it. `markFocus` shows it with the focus; the mouse layer also over what the pad skips. */
export function showIconTip(button: HTMLElement) {
  const tip = document.createElement('div')
  tip.className = 'b-icon-tip'
  tip.setAttribute('aria-hidden', 'true')
  // Manual popovers escape clipped scroll containers and transforms without taking focus.
  const topLayer = typeof tip.showPopover === 'function'
  if (topLayer) tip.setAttribute('popover', 'manual')
  const host = button.closest('dialog[open]') ?? document.body
  host.append(tip)
  if (topLayer && tip.isConnected) tip.showPopover()
  // The press opened a field to write in (重命名): the name of what was pressed would only cover what is beside it.
  let writing = false
  const position = () => {
    const r = button.getBoundingClientRect()
    const x = r.left + r.width / 2, y = r.top + r.height / 2
    tip.style.visibility = button.contains(document.elementFromPoint?.(x, y) ?? null) && !button.matches(':disabled') && !writing ? 'visible' : 'hidden'
    const above = r.top - tip.offsetHeight - 6
    const below = r.bottom + 6
    const topEdge = button.closest('main')?.getBoundingClientRect().top ?? 0
    const nearToolbar = button.closest('header') || above < topEdge + 56
    const down = above < 8 || (nearToolbar && below + tip.offsetHeight <= innerHeight - 8)
    tip.style.top = Math.max(8, Math.min(down ? below : above, innerHeight - tip.offsetHeight - 8)) + 'px'
    tip.style.left = Math.max(8, Math.min(x - tip.offsetWidth / 2, innerWidth - tip.offsetWidth - 8)) + 'px'
  }
  const wrote = (event: FocusEvent) => { if ((event.target as Element).matches?.('input, textarea')) { writing = true; position() } }
  const refresh = () => { tip.textContent = button.dataset.tip ?? ''; position() }
  const watch = new MutationObserver(refresh)
  watch.observe(button, { attributes: true, attributeFilter: ['data-tip', 'disabled'] })
  const resize = new ResizeObserver(position)
  resize.observe(button)
  refresh()
  document.addEventListener('focusin', wrote)
  window.addEventListener('scroll', position, true)
  window.addEventListener('resize', position)
  return () => {
    document.removeEventListener('focusin', wrote)
    window.removeEventListener('scroll', position, true)
    window.removeEventListener('resize', position)
    watch.disconnect()
    resize.disconnect()
    tip.remove()
  }
}

/**
 * Marks `element` as the one focused control: `data-pad-focus` and its height for the cut. Returns the cleanup.
 * The 光 behind it needs a positioned control; blocks.css makes a static one relative with a rule that any other
 * position beats (`:where` in the bottom `theme` layer), so no style is read here (focus-speed: one style recalculation a step). `held`: a number or slider picked up by the controller (‹ › beside it).
 */
export function markFocus(element: HTMLElement, held = false): () => void {
  const untrack = trackSliceHeight(element)
  const dismiss = element.dataset.tip && !element.matches(':disabled') ? showIconTip(element) : undefined
  element.setAttribute('data-pad-focus', focusForm(element))
  if (held) element.setAttribute('data-pad-held', '')
  return () => {
    dismiss?.()
    untrack()
    element.removeAttribute('data-pad-focus'); element.removeAttribute('data-pad-held')
  }
}

/** REFIT (design.md §3.12 焦点): anything taller than this is not a row: its focus is a ring of 光 around it, not a fill. */
export const FRAME_ABOVE = 72
/** SHAPE-05 (design.md §3.17 焦点跟着对象的形): where you write, and real things (a switch, a colour dot, a canvas), are ringed. */
const ringed = 'input:not([type="checkbox"], [type="radio"], [type="range"], [type="color"]), textarea, canvas, [data-pad-cover], [contenteditable], .ui-switch, .b-swatches:not([data-named]) > button'
/**
 * `''`: what you press (a button, a dropdown, a tab, a row) turns 光 as a whole, in its own outline.
 * `'frame'`: a ring of 光 around what you write in, a real thing, or anything taller than a row (a card).
 * `'figure'`: nothing drawn around it (维护人 12-08「这个 3D 模型为什么要有一个方框呢？」): a 3D figure that stands on the slab
 * (`data-pad-figure`) shows the focus on itself, the part it is on lit in 光, never a box around its canvas.
 */
export const focusForm = (element: HTMLElement): '' | 'frame' | 'figure' =>
  element.matches('[data-pad-figure]') ? 'figure'
    // SHAPE-FIX: a row is a row however many lines it wraps to (a long title): it turns 光 as a whole, never a ring.
    : element.matches(ringed) || (element.offsetHeight > FRAME_ABOVE && !element.matches('.b-opt')) ? 'frame' : ''

/** A small filled piece (the footer's draft mark, a badge). SHAPE-03 (design.md §3.17): straight, not cut. */
export const Slice = forwardRef<HTMLSpanElement, HTMLAttributes<HTMLSpanElement> & { children?: ReactNode
  /** What fills it: 板, 光 or 警 with the text the theme puts on it. Default 板. */
  fill?: 'slab' | 'acid' | 'alert' }>(({ fill = 'slab', className, ...props }, ref) =>
  <span ref={ref} className={className ? `b-slice ${className}` : 'b-slice'} data-fill={fill} {...props} />)
Slice.displayName = 'Slice'
