// TASTE-202 · 斜板。The one slab of the app: a page says where it wants it (`useSlab`), the slab slides there in 500ms;
// a theme change (shape, angle) moves it in 300ms, so nothing ever jumps. Texture is the root's `data-tex` (CSS only).
// What follows the edges reads `useSlabGeometry()` (TASTE-210 labels, TASTE-304 the 3D controller).
import { createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { useReducedMotion } from 'motion/react'
import { currentTheme, lean, subscribeTheme, type Lean, type Theme } from '../theme'
import scale from '../theme/scale.json'
import { mockFrame, slabEase, slabGeometry, tweenPoints, type SlabFrame, type SlabGeometry, type SlabSpec } from './slabGeometry'

/**
 * Where a page wants the slab: fixed page coordinates, or (TASTE-404) a rule from the page area's size and the theme's
 * lean to them. A rule follows the window as it is dragged without counting as a new place to slide to; keep it the
 * same function for as long as the page is shown (define it once, outside the render).
 */
export type SlabPlace = SlabSpec | ((frame: SlabFrame, lean: Lean) => SlabSpec)
const resolve = (place: SlabPlace | null, frame: SlabFrame, theme: Theme): SlabSpec | null =>
  typeof place === 'function' ? place(frame, lean(theme.angle)) : place

interface SlabState { spec: SlabPlace | null; frame: SlabFrame; theme: Theme }
interface SlabControl { state: SlabState; setFrame: (frame: SlabFrame) => void }
const SlabContext = createContext<SlabControl | null>(null)

/**
 * Who wants the slab where. Every `useSlab` holds one claim, in the order they mounted; the newest claim wins and the
 * others wait their turn (a page over App's default, a sub-page over its page). It never changes once made, so a
 * `useSlab` does not re-run when the slab moves: two claims asking for different places no longer undo each other.
 */
interface SlabClaims { add: (spec: SlabPlace | null) => number; update: (id: number, spec: SlabPlace | null) => void; remove: (id: number) => void }
const ClaimContext = createContext<SlabClaims | null>(null)

const same = (a: SlabPlace | null, b: SlabPlace | null) => a === b
  || (!!a && !!b && typeof a !== 'function' && typeof b !== 'function' && a.l === b.l && a.r === b.r && a.at === b.at)

/** Holds where the slab should be. One per window, around the pages and the `<Slab>`. */
export function SlabProvider({ children, theme: given }: { children: ReactNode
  /** The theme to lean by; default the current theme (theme/current.ts). */
  theme?: Theme }) {
  const [spec, setSpec] = useState<SlabPlace | null>(null)
  const [frame, setFrame] = useState<SlabFrame>(mockFrame)
  const [current, setCurrent] = useState(currentTheme)
  useEffect(() => subscribeTheme(setCurrent), [])
  const theme = given ?? current
  const claims = useMemo<SlabClaims>(() => {
    const held = new Map<number, SlabPlace | null>()
    let next = 0
    const settle = () => { const wanted = [...held.values()].at(-1) ?? null; setSpec((now: SlabPlace | null) => same(now, wanted) ? now : wanted) }
    return {
      add: wanted => { const id = next++; held.set(id, wanted); settle(); return id },
      update: (id, wanted) => { if (held.has(id) && !same(held.get(id)!, wanted)) { held.set(id, wanted); settle() } },
      remove: id => { if (held.delete(id)) settle() },
    }
  }, [])
  const control = useMemo<SlabControl>(() => ({ state: { spec, frame, theme }, setFrame }), [spec, frame, theme])
  return <ClaimContext.Provider value={claims}><SlabContext.Provider value={control}>{children}</SlabContext.Provider></ClaimContext.Provider>
}

/**
 * A page puts the slab where it wants it (page coordinates, or a rule: `SlabPlace`); `null` parks it off the right. The newest `useSlab` still
 * mounted wins; when it unmounts, the one before it takes over (blocks-followups: App's default and a page's own place).
 */
export function useSlab(spec: SlabPlace | null): void {
  const claims = useContext(ClaimContext)
  const wanted = useRef(spec); wanted.current = spec
  const id = useRef<number | null>(null)
  useLayoutEffect(() => {
    if (!claims) return
    const mine = claims.add(wanted.current); id.current = mine
    return () => { claims.remove(mine); id.current = null }
  }, [claims])
  useLayoutEffect(() => {
    if (claims && id.current !== null) claims.update(id.current, wanted.current)
  }, [claims, ...(typeof spec === 'function' ? [spec, 0, 0] : [spec?.l, spec?.r, spec?.at])])   // eslint-disable-line react-hooks/exhaustive-deps -- by value
}

/** Where the slab is going (its resting geometry for the current page, theme and size). Null outside a `SlabProvider`. */
/** The slab drawn for `element`'s page: the nearest one up the tree in the same theme scope (R3-08: a sample inside
 *  the page has its own slab, which is not the page's). */
export function slabOf(element: Element): SVGSVGElement | null {
  const scope = element.closest('[data-theme-scope]')
  for (let up = element.parentElement; up; up = up.parentElement)
    for (const slab of up.querySelectorAll<SVGSVGElement>('svg[data-slab]')) if (slab.closest('[data-theme-scope]') === scope) return slab
  return null
}

export function useSlabGeometry(): SlabGeometry | null {
  const control = useContext(SlabContext)
  if (!control) return null
  const { spec, frame, theme } = control.state
  return slabGeometry(resolve(spec, frame, theme), lean(theme.angle), frame)
}

/** The slab itself: fills its positioned parent (the page area) and draws the polygon for the current texture. */
export function Slab() {
  const control = useContext(SlabContext)
  if (!control) throw new Error('Slab needs a SlabProvider around it')
  const { spec, frame, theme } = control.state
  const box = useRef<SVGSVGElement>(null)
  const reduce = useReducedMotion()
  const target = useMemo(() => slabGeometry(resolve(spec, frame, theme), lean(theme.angle), frame).points, [spec, theme, frame])
  const [points, setPoints] = useState(target)
  const shown = useRef(points), last = useRef({ spec, frame })
  // The page the window opens on is placed, not slid to (it declares its slab in the same frame the slab mounts).
  const opened = useRef(false)
  useEffect(() => { const id = requestAnimationFrame(() => { opened.current = true }); return () => cancelAnimationFrame(id) }, [])

  // Follow the page area's size.
  const setFrame = control.setFrame
  useLayoutEffect(() => {
    const element = box.current?.parentElement
    if (!element) return
    // In the page's own px: a slab inside a scaled picture (R3-07's sample) lays out in the picture's frame, not the screen's.
    const measure = () => {
      const { width, height } = element.getBoundingClientRect()
      const zoom = element.offsetWidth > 0 ? width / element.offsetWidth : 1, scaled = Math.abs(zoom - 1) > 0.02
      if (width > 0 && height > 0) setFrame(scaled ? { width: width / zoom, height: height / zoom } : { width, height })
    }
    measure()
    // Drawn in the frame the size changed in (TASTE-404): a resize that waits for React's next task shows the old shape stretched for a frame.
    const watch = new ResizeObserver(() => flushSync(measure))
    watch.observe(element)
    return () => watch.disconnect()
  }, [setFrame])

  // Slide from where it is now to where it should be.
  useEffect(() => {
    const pageChanged = !Object.is(last.current.spec, spec), resized = last.current.frame !== frame
    last.current = { spec, frame }
    const from = shown.current
    const duration = reduce || !opened.current || (resized && !pageChanged) ? 0 : pageChanged ? scale.motion.slab : scale.motion.page
    if (!duration) { shown.current = target; setPoints(target); return }
    let frameId = 0
    const start = performance.now()
    const tick = (now: number) => {
      const t = Math.min(1, (now - start) / duration)
      shown.current = tweenPoints(from, target, slabEase(t)); setPoints(shown.current)
      if (t < 1) frameId = requestAnimationFrame(tick)
    }
    frameId = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(frameId)
  }, [target])   // eslint-disable-line react-hooks/exhaustive-deps -- `target` already carries spec, theme and frame

  const text = points.map(v => v.toFixed(1)).join(' ')
  return <svg ref={box} className="b-slab" viewBox={`0 0 ${frame.width} ${frame.height}`} preserveAspectRatio="none" aria-hidden="true" data-slab="">
    <defs><pattern id="b-slab-scan" width="4" height="4" patternUnits="userSpaceOnUse"><rect width="4" height="1" fill="currentColor" /></pattern></defs>
    <polygon className="b-slab-fill" points={text} />
    <polygon className="b-slab-scan" points={text} fill="url(#b-slab-scan)" />
    <polygon className="b-slab-line" points={text} />
  </svg>
}
