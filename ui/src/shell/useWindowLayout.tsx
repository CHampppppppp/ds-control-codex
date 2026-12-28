// TASTE-404: the window's size, measured once for the whole app, and the layout design.md §3.11 makes of it.
// The shell writes what CSS needs as variables on `.ds-app` (no breakpoints, so dragging the window moves things a
// pixel at a time); pages read the numbers with `useWindowLayout()`.
import { createContext, useContext, useLayoutEffect, useMemo, useState, type RefObject } from 'react'
import { flushSync } from 'react-dom'
import { currentTheme, lean, subscribeTheme } from '../theme'
import { BARS, windowLayout, type WindowLayout } from './windowLayout'

interface Measured { W: number; P: number; left: number }
const Context = createContext<WindowLayout | null>(null)
export const WindowLayoutContext = Context

/** The layout for the window as it is now; null outside the app shell. */
export function useWindowLayout(): WindowLayout | null { return useContext(Context) }

/**
 * Measures the window around `stage` (the page area under the tabs): its width, the height left below the stage's top,
 * and how far the stage sits from the window's left. Writes the shell's variables onto `app` and gives the layout.
 */
export function useMeasuredLayout(app: RefObject<HTMLElement | null>, stage: RefObject<HTMLElement | null>): WindowLayout {
  const [size, setSize] = useState<Measured>(() => ({ W: window.innerWidth || 1180, P: Math.max(0, (window.innerHeight || 808) - 124), left: 0 }))
  const [theme, setTheme] = useState(currentTheme)
  useLayoutEffect(() => subscribeTheme(setTheme), [])
  useLayoutEffect(() => {
    const measure = () => {
      const element = stage.current
      if (!element) return
      const box = element.getBoundingClientRect(), W = document.documentElement.clientWidth || window.innerWidth
      // The page area runs from the stage's top (as if scrolled to the top) to the window's bottom.
      // …less the footer (48, fixed to the window's bottom): P = H − 顶栏 − 底栏 (design.md §3.11).
      const P = Math.max(0, Math.round(window.innerHeight - (box.top + window.scrollY) - BARS.bottom)), left = box.left
      setSize(now => now.W === W && now.P === P && now.left === left ? now : { W, P, left })
    }
    measure()
    // In the frame the window changed size, so the page, the variables and the slab move together.
    const now = () => flushSync(measure)
    const watch = new ResizeObserver(now)
    if (app.current) watch.observe(app.current)
    window.addEventListener('resize', now)
    return () => { watch.disconnect(); window.removeEventListener('resize', now) }
  }, [app, stage])
  const layout = useMemo(() => windowLayout(size.W, size.P, lean(theme.angle)), [size.W, size.P, theme.angle])
  // Straight onto the element, in the same frame as the measurement: the slab and the page move together.
  useLayoutEffect(() => {
    const element = app.current
    if (!element) return
    const set = (name: string, px: number) => element.style.setProperty(name, `${px}px`)
    set('--gutter', layout.g); set('--window-width', layout.W); set('--page-height', layout.P); set('--stage-left', size.left)
    set('--stage-x', layout.X0); set('--stage-width', layout.S); set('--settings-list', Math.round(layout.settings.listW))
    element.toggleAttribute('data-hide-name', layout.hideName)
    element.toggleAttribute('data-no-numeral', !layout.showNumeral)
  }, [app, layout, size.left])
  return layout
}
