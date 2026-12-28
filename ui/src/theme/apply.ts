// TASTE-102: a theme onto the root element. Changing theme changes only these root variables and the texture mark;
// nothing below the root is touched. R3-02: the same onto any element, a theme scope that wears another theme. The variable names are the colours of scale.css (scripts/gen-theme.mjs).
import { alertNear, derive, type Derived, type Texture, type Theme } from './model'
import { drawnTexture, markDegrade, setDegrade, subscribeDegrade } from './degrade'
import { currentTheme } from './current'

export type ColorKey = { [K in keyof Derived]: Derived[K] extends string ? K : never }[keyof Derived]

/** derive() keys that become root colour variables, in the order of scripts/gen-theme.mjs. `barBase` is for contrast only. */
export const colorKeys: readonly ColorKey[] = [
  'paper', 'ink', 'ink2', 'ink3', 'rule', 'slab', 'acid', 'alert',
  'slabBase', 'slabFill', 'slabTint', 'onSlab', 'onSlab2', 'onPlate', 'onAcid', 'onAlert',
  'bar', 'onBar', 'onBar2', 'onBar3', 'alertInk', 'alertSlab', 'alertBar', 'wire', 'slabInk', 'shellLine', 'focusLine', 'slotBg', 'slotFg', 'slotLine',
  'artHi', 'dialZone', 'dialDot', 'outside',
]

/** `onSlab2` → `on-slab-2`. */
export const cssName = (key: string): string => key.replace(/([A-Z0-9])/g, '-$1').toLowerCase()

/** Every root variable a theme sets, with its value. */
export function themeVariables(theme: Theme): Record<string, string> {
  const d = derive(theme), vars: Record<string, string> = {}
  for (const key of colorKeys) vars[`--${cssName(key)}`] = d[key]
  const [tl, tr, br, bl] = d.lean.cut
  Object.assign(vars, {
    '--lean-l': d.lean.l.toFixed(4), '--lean-r': d.lean.r.toFixed(4),
    '--cut-tl': tl.toFixed(4), '--cut-tr': tr.toFixed(4), '--cut-br': br.toFixed(4), '--cut-bl': bl.toFixed(4),
  })
  return vars
}

/** Which theme each scope wears (R3-02): the window's root and every element `applyTheme` was given. */
const worn = new WeakMap<Element, Theme>()

/**
 * Put `theme` on `root` (the window's root by default, or any element: a theme scope, R3-02): its variables,
 * `data-theme-scope`, `data-theme-tex` (the texture it chose), `data-tex` (the texture drawn: 平涂 while degraded,
 * TASTE-106), `data-tone` (light · dark) and `data-alert` (TASTE-214). Everything inside the element reads the scope's
 * variables, so the blocks wear it with no change; texture and 警-near-光 reach them as variables too (theme/scope.css),
 * never as a selector on an ancestor, so an outer scope's texture cannot leak into an inner one.
 * Choosing a texture again on the window's root forgets an earlier over-budget.
 */
export function applyTheme(theme: Theme, root: HTMLElement = document.documentElement): void {
  paint(theme, root, true)
}

/** `chosen`: the player chose this theme for the window, so a texture change forgets over-budget. A scope (`wearTheme`)
 *  shows another theme in a part of the window and leaves the window's over-budget alone. */
function paint(theme: Theme, root: HTMLElement, chosen: boolean): void {
  for (const [name, value] of Object.entries(themeVariables(theme))) root.style.setProperty(name, value)
  const d = derive(theme), before = root.dataset.themeTex
  worn.set(root, theme)
  root.dataset.themeScope = ''
  root.dataset.themeTex = d.tex
  if (chosen && before && before !== d.tex) setDegrade('overBudget', false)
  markDegrade(root)
  root.dataset.tone = d.dark ? 'dark' : 'light'
  root.dataset.alert = alertNear(theme) ? 'near' : 'apart'
}

/**
 * R3-02: puts `theme` on `element` as a scope and keeps its drawn texture following the degrade reasons (low power,
 * reduced motion, slow flips). Returns the way to take it off again: the variables and marks are removed, and the
 * element wears whatever scope is around it.
 */
export function wearTheme(element: HTMLElement, theme: Theme): () => void {
  paint(theme, element, false)
  const stop = subscribeDegrade(() => markDegrade(element))
  return () => {
    stop()
    for (const name of Object.keys(themeVariables(theme))) element.style.removeProperty(name)
    for (const mark of ['themeScope', 'themeTex', 'tex', 'degrade', 'tone', 'alert'] as const) delete element.dataset[mark]
    worn.delete(element)
  }
}

/** What {@link themeScopeOf} answers. */
export interface ThemeScopeInfo {
  /** The element that carries the scope: the nearest `[data-theme-scope]` at or above, else the document's root. */
  element: HTMLElement
  /** The theme it wears (the current theme for the root when nothing was applied there yet). */
  theme: Theme
  /** The texture drawn there right now (平涂 while degraded). */
  tex: Texture
  /** Every variable the theme sets there (`--paper`, `--on-slab-2`, `--lean-l` …), as `themeVariables` gives them. */
  variables: Record<string, string>
  /** The derived colours alone, by derive() key (`paper`, `onSlab2` …): what a colour scan may accept in that scope. */
  colors: Record<ColorKey, string>
}

/**
 * R3-02: which theme scope `element` belongs to and the derived colours there. For checks (R3-01's colour scan reads
 * the allowed colours per element from here) and for code that must draw what CSS cannot (a canvas, a 3D view).
 * Surfaces inside a scope (a card, a drawer, a warning moment) re-map `--paper` / `--ink` locally; this answers the
 * scope's own theme, which is where every one of those re-mapped colours comes from.
 */
export function themeScopeOf(element: Element, fallback: () => Theme = currentTheme): ThemeScopeInfo {
  const doc = element.ownerDocument, top = doc.documentElement
  const scope = (element.closest('[data-theme-scope]') as HTMLElement | null) ?? top
  const theme = worn.get(scope) ?? fallback()
  const d = derive(theme), colors = {} as Record<ColorKey, string>
  for (const key of colorKeys) colors[key] = d[key]
  return { element: scope, theme, tex: (scope.dataset.tex as Texture | undefined) ?? drawnTexture(d.tex), variables: themeVariables(theme), colors }
}
