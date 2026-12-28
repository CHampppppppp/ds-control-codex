// TASTE-301: the theme the interface is wearing right now, in memory, with a subscription. The 3D stage reads it and
// re-skins in place when it changes. It starts at the default preset; the stored theme (config.json, TASTE-105) is put
// on by `followStoredTheme` in stored.ts whenever native's status says it changed.
//
// R3-10: it also knows *which* theme that is (a preset's id or one of the player's own), so every place that shows the
// theme's name reads it here and changes in the same moment the colours do (`themeName` in entries.ts turns the id into
// the name, in the current language).
import { defaultPreset } from './presets'
import { normalize, type Theme } from './model'

type Listener = (theme: Theme) => void

let current: Theme = normalize(defaultPreset.theme)
let currentId: string = defaultPreset.id
const listeners = new Set<Listener>()

/** FIX-1207: a theme the window wears for a while without choosing it (工坊 › 主题 wears the one being edited, draft
 *  and all, on the whole window). Everything that follows the current theme follows it; leaving puts the chosen one back. */
let trying: Theme | null = null

export const currentTheme = (): Theme => trying ?? current
/** R3-10: the id of the theme being worn (a preset's or one of the player's own). */
export const currentThemeId = (): string => currentId

/**
 * Switches the theme: normalised, then every subscriber hears it once. `id` names the theme it is; left out, the id
 * stays (a value being edited is still that theme; another window's page gets only the values). Setting the same values
 * and id again is a no-op.
 */
export function setCurrentTheme(theme: Theme, id?: string): void {
  const next = normalize(theme)
  const nextId = id ?? currentId
  if (nextId === currentId && JSON.stringify(next) === JSON.stringify(current)) return
  current = next
  currentId = nextId
  for (const listener of [...listeners]) listener(currentTheme())
}

/** FIX-1207: wear `theme` on the window for now (null: back to the chosen one). Every subscriber hears the change. */
export function tryTheme(theme: Theme | null): void {
  const before = currentTheme()
  trying = theme && normalize(theme)
  const now = currentTheme()
  if (JSON.stringify(now) === JSON.stringify(before)) return
  for (const listener of [...listeners]) listener(now)
}

export function subscribeTheme(listener: Listener): () => void {
  listeners.add(listener)
  return () => { listeners.delete(listener) }
}

/** Where a stage reads its theme from. The default is {@link currentTheme}; a preview can hand in its own. */
export interface ThemeSource {
  get(): Theme
  subscribe(listener: Listener): () => void
}

export const currentThemeSource: ThemeSource = { get: currentTheme, subscribe: subscribeTheme }
