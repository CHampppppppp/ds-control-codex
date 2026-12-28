// TASTE-103: the theme crosses to native code. The main page sends what it wears (`themeShown`: the eight values and
// what derive() made of them) whenever it changes; native code passes it to every window (Sources/ds-pad/ThemeHub.swift),
// and the pages in other windows (the wheel, the memo panel) take it with receiveNativeTheme().
import { applyTheme } from './apply'
import { currentTheme, currentThemeSource, setCurrentTheme, subscribeTheme, type ThemeSource } from './current'
import { derive, type Theme } from './model'
import { drawnTexture, subscribeDegrade } from './degrade'

/**
 * The `themeShown` payload. Native code reads the colour roles of colorKeys plus `dark` and `tex`. `theme` is what was
 * chosen; `derived` is what is drawn, so its `tex` is 平涂 while the interface is degraded (TASTE-106).
 */
export const themeMessage = (theme: Theme) => ({ theme, derived: derive({ ...theme, tex: drawnTexture(theme.tex) }) })

interface Bridge {
  request<T>(type: string, payload?: object): Promise<T>
  subscribeActivity(listener: (active: boolean) => void): () => void
}

/** Sends the current theme now, whenever it changes, and again whenever the native side comes back. */
export function connectNativeTheme(bridge: Bridge, source: ThemeSource = currentThemeSource): () => void {
  // No native side (the preview, a browser) is fine: the page still wears the theme.
  const send = (theme: Theme) => { bridge.request('themeShown', themeMessage(theme)).catch(() => {}) }
  send(source.get())
  const offTheme = source.subscribe(send)
  const offActivity = bridge.subscribeActivity(active => { if (active) send(source.get()) })
  const offDegrade = subscribeDegrade(() => send(source.get()))
  return () => { offTheme(); offActivity(); offDegrade() }
}

declare global { interface Window { __dsTheme?: (theme: Theme) => void; __dsThemePending?: Theme } }

/** In a page of another window: wear the theme native code hands over, now and on every change. */
export function receiveNativeTheme(root: HTMLElement = document.documentElement): () => void {
  // The current theme at once (the default preset until native code hands one over), then every change.
  applyTheme(currentTheme(), root)
  const off = subscribeTheme(theme => applyTheme(theme, root))
  window.__dsTheme = theme => setCurrentTheme(theme)
  const pending = window.__dsThemePending
  delete window.__dsThemePending
  if (pending) setCurrentTheme(pending)
  return () => { off(); delete window.__dsTheme }
}
