// TASTE-106: the performance budget and when 全息 / 辉光 fall back to 平涂 (design.md §3.10 rule 7).
//
// Three reasons, any one is enough:
//   reduced     the system asks for reduced motion (read live from the media query);
//   lowPower    macOS Low Power Mode (the app window tells the page; see AppWindow.swift `__dsControlPower`);
//   overBudget  page flips keep missing the frame budget on this machine (measured here, see `recordFlip`).
// The result is two marks on the root: `data-tex` is the texture actually drawn (flat while degraded), `data-theme-tex`
// the one the theme chose, and `data-degrade` lists the reasons. CSS keyed on `[data-tex="holo"]` / `[data-tex="glow"]`
// therefore falls back with no change; the 3D stage reads `drawnTexture()`.
import type { Texture } from './model'

export type DegradeReason = 'reduced' | 'lowPower' | 'overBudget'

/**
 * The budget, measured in the app's WKWebView.
 * `idleCpu` is checked by that script, not at runtime (a page cannot read its own CPU); the frame numbers are checked
 * here on every flip the pages report.
 */
export const budget = {
  /** Percent of one core, all WebKit processes of the window together, while nothing moves. */
  idleCpu: 1,
  /** Average frames per second during a page flip. */
  flipFps: 50,
  /** No single frame of a flip may take longer than this (ms): about three missed frames at 60 Hz. */
  flipWorstMs: 50,
  /** This many flips in a row over budget before falling back; one slow flip (a page's first paint) is not enough. */
  strikes: 3,
} as const

export interface FlipSample { fps: number; worst: number }

/** Whether one flip missed the budget. A flip with too few frames to judge (under 4) is not held against the page. */
export const overBudget = (frames: readonly number[]): boolean => {
  const timed = frames.filter(ms => ms > 0)
  if (timed.length < 4) return false
  const average = timed.reduce((sum, ms) => sum + ms, 0) / timed.length
  return 1000 / average < budget.flipFps || Math.max(...timed) > budget.flipWorstMs
}

type Listener = () => void
const listeners = new Set<Listener>()
const flags = new Set<DegradeReason>()
let strikes = 0

const reducedQuery = (): MediaQueryList | null =>
  typeof window !== 'undefined' && typeof window.matchMedia === 'function' ? window.matchMedia('(prefers-reduced-motion: reduce)') : null

/** Why the interface is degraded right now, in a fixed order; empty when it is not. */
export function degradeReasons(): DegradeReason[] {
  const reasons: DegradeReason[] = []
  if (reducedQuery()?.matches) reasons.push('reduced')
  if (flags.has('lowPower')) reasons.push('lowPower')
  if (flags.has('overBudget')) reasons.push('overBudget')
  return reasons
}

/** The texture to draw for the theme's `chosen` one: 平涂 while anything degrades, else the theme's own. */
export const drawnTexture = (chosen: Texture): Texture => degradeReasons().length ? 'flat' : chosen

const notify = (): void => { for (const listener of [...listeners]) listener() }

/** Turns a reason on or off (`reduced` follows the system and cannot be set). Listeners hear only real changes. */
export function setDegrade(reason: Exclude<DegradeReason, 'reduced'>, on: boolean): void {
  if (flags.has(reason) === on) return
  if (on) flags.add(reason); else flags.delete(reason)
  if (reason === 'overBudget' && !on) strikes = 0
  notify()
}

/**
 * One page flip's frame intervals (ms). `budget.strikes` flips over budget in a row turn `overBudget` on; it stays on
 * for the session (the machine will not get faster) until the theme's texture is chosen again, which clears it.
 */
export function recordFlip(frames: readonly number[]): void {
  if (!overBudget(frames)) { strikes = 0; return }
  strikes += 1
  if (strikes >= budget.strikes) setDegrade('overBudget', true)
}

/** Samples frame intervals for `ms` (a flip's length) and records them. Resolves with whether it was over budget. */
export function measureFlip(ms: number): Promise<boolean> {
  return new Promise(resolve => {
    const frames: number[] = []
    let last = performance.now()
    const end = last + ms
    const step = (now: number): void => {
      frames.push(now - last); last = now
      if (now < end) { window.requestAnimationFrame(step); return }
      recordFlip(frames.slice(1))
      resolve(overBudget(frames.slice(1)))
    }
    window.requestAnimationFrame(step)
  })
}

export function subscribeDegrade(listener: Listener): () => void {
  const query = reducedQuery()
  if (!listeners.size) query?.addEventListener?.('change', notify)
  listeners.add(listener)
  return () => { listeners.delete(listener); if (!listeners.size) query?.removeEventListener?.('change', notify) }
}

/** Puts the marks on `root` for its theme texture (`data-theme-tex`, set by applyTheme). */
export function markDegrade(root: HTMLElement = document.documentElement): void {
  const chosen = (root.dataset.themeTex ?? root.dataset.tex ?? 'flat') as Texture
  const reasons = degradeReasons()
  root.dataset.tex = reasons.length ? 'flat' : chosen
  if (reasons.length) root.dataset.degrade = reasons.join(' ')
  else delete root.dataset.degrade
}

/** What the native window may set before the page loads, and call when Low Power Mode changes. */
interface NativePower { low: boolean; set?: (low: boolean) => void }
declare global { interface Window { __dsControlPower?: NativePower } }

/**
 * Starts following the three reasons for `root`: the system setting, the native power state, and recorded flips.
 * Returns the way to stop. Called once by the app at start; previews and tests may call it on their own root.
 */
export function watchDegrade(root: HTMLElement = document.documentElement): () => void {
  const power = window.__dsControlPower
  if (power) {
    setDegrade('lowPower', power.low)
    power.set = low => { power.low = low; setDegrade('lowPower', low) }
  }
  markDegrade(root)
  const stop = subscribeDegrade(() => markDegrade(root))
  return () => { stop(); if (power) delete power.set }
}

/** Test-only: forget flags, strikes and listeners. */
export function resetDegrade(): void { flags.clear(); strikes = 0; listeners.clear() }
