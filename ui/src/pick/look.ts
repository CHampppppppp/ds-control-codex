// TASTE-803: how the islands over other programs wear the theme: the theme's bar,
// which gives way to the accent (who acts, and whether under the guard) when the two are too close.
import { contrast, distance, mix } from '../theme/color'
import { derive, type Theme } from '../theme/model'

export interface IslandLook { fill: string; text: string; text2: string; key: string }

export function islandLook(theme: Theme, accents: readonly string[]): IslandLook {
  const d = derive(theme)
  const worst = (color: string) => Math.min(...accents.map(accent => contrast(accent, color)))
  let fill = d.barBase, text = d.onBar, text2 = d.onBar2
  if (worst(fill) < 3) {
    [fill, text] = worst(d.paper) >= worst(d.ink) ? [d.paper, d.ink] : [d.ink, d.paper]
    text2 = mix(text, fill, 0.35)
  }
  const key = [d.slab, d.acid].find(color => contrast(color, fill) >= 3 && accents.every(accent => distance(accent, color) >= 25)) ?? text
  return { fill, text, text2, key }
}

/** Puts the look on what the islands stand in. */
export function wearIslands(element: HTMLElement, theme: Theme, accents: readonly string[]): void {
  const look = islandLook(theme, accents)
  for (const [name, value] of [['--island', look.fill], ['--island-text', look.text], ['--island-text-2', look.text2], ['--island-key', look.key]]) element.style.setProperty(name, value)
}
