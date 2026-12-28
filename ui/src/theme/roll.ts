// TASTE-606 · 随机一套. One press of the dice in 工坊 › 主题 makes a theme:
// - 光 acid, bright and saturated, any hue;
// - 底 at one of the two ends, light or dark, barely tinted;
// - 字 decided by 底 (the other end, in 底's hue);
// - 板 a hue well away from 光's (at least 90° round the wheel);
// - 警 warm (red to orange);
// - the angle −16°…16°, the texture one of the three.
// It is then held to the six guard readings (design.md §3.13 D) and, as a designer's call, to 「配好了」 2 and 3 (板 and 底,
// 光 and 警 tell apart). A roll that misses is rolled again, at most 20 times; should all 20 miss, the last try's colours give
// way to a plain pair that always reads, so the dice never hand out a theme one cannot read.
// No DOM, no React. A seed gives the same theme every time.
import { contrast, distance, hex } from './color'
import { ALERT_FLOOR, guardReadings, textures, type Theme } from './model'

/** How many tries one press gets. */
export const ROLL_TRIES = 20
export const ROLL_ANGLE = 16
/** At least this far apart on the hue wheel: 板 and 光. */
const HUE_APART = 90
/** 「配好了」 2 and 3: colour distance that tells two places apart. */
const APART = 25

/** mulberry32: a small seeded generator, 0 ≤ x < 1. */
export function seeded(seed: number): () => number {
  let a = seed >>> 0
  return () => {
    a = (a + 0x6d2b79f5) >>> 0
    let t = Math.imul(a ^ (a >>> 15), 1 | a)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

/** HSL (hue in degrees, saturation and lightness 0…1) as `#rrggbb`. */
export function hsl(h: number, s: number, l: number): string {
  const k = (n: number) => (n + h / 30) % 12, a = s * Math.min(l, 1 - l)
  const f = (n: number) => l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1))
  return hex([f(0), f(8), f(4)].map(v => v * 255))
}

/** One throw of the rules, before the guards. */
export function throwTheme(random: () => number): Theme {
  const between = (lo: number, hi: number) => lo + (hi - lo) * random()
  const acidHue = between(0, 360)
  const acid = hsl(acidHue, between(0.88, 1), between(0.5, 0.6))
  const dark = random() < 0.5, tint = between(0, 360)
  const paper = dark ? hsl(tint, between(0.2, 0.5), between(0.03, 0.09)) : hsl(tint, between(0.05, 0.3), between(0.94, 0.99))
  const ink = dark ? hsl(tint, between(0.2, 0.5), between(0.9, 0.96)) : hsl(tint, between(0.3, 0.6), between(0.05, 0.11))
  const slabHue = (acidHue + between(HUE_APART, 360 - HUE_APART)) % 360
  const slab = hsl(slabHue, between(0.6, 1), between(0.32, 0.6))
  const alertHue = (between(-12, 32) + 360) % 360
  const alert = hsl(alertHue, between(0.85, 1), between(0.5, 0.6))
  const angle = Math.round(between(-ROLL_ANGLE, ROLL_ANGLE)) + 0
  const tex = textures[Math.min(textures.length - 1, Math.floor(random() * textures.length))]
  return { shape: 'para', angle, tex, colors: { paper, ink, slab, acid, alert } }
}

/**
 * All six guard readings over their floors, 板 tells from 底 (or the texture draws its edge), 光 from 警 — and 警 already
 * at its editing floor against 底, so the guards change nothing: what the window tries on is what 保存 keeps.
 */
export function rollPasses(theme: Theme): boolean {
  const { paper, slab, acid, alert } = theme.colors
  return guardReadings(theme).every(reading => reading.ok)
    && (distance(slab, paper) >= APART || theme.tex !== 'flat')
    && distance(acid, alert) >= APART
    && contrast(alert, paper) >= ALERT_FLOOR
}

/** The plain pair that always reads, for the case all tries miss: black on white or white on near-black, 光 and 警 kept from the rules. */
export function plain(last: Theme): Theme {
  const dark = last.colors.paper < '#808080'
  const colors = dark
    ? { paper: '#0a0a0a', ink: '#f5f5f5', slab: '#0062f2', acid: '#d4ff2a', alert: '#ff4b26' }
    : { paper: '#ffffff', ink: '#0b1026', slab: '#0062f2', acid: '#d4ff2a', alert: '#ff4b26' }
  return { ...last, colors }
}

export interface Roll { theme: Theme; tries: number }

/** One press: throws until a theme passes, at most {@link ROLL_TRIES} times. `seed` fixes the result. */
export function rollTheme(seed: number = Math.floor(Math.random() * 2 ** 32)): Roll {
  const random = seeded(seed)
  let theme = throwTheme(random)
  for (let tries = 1; ; tries++) {
    if (rollPasses(theme)) return { theme, tries }
    if (tries >= ROLL_TRIES) return { theme: plain(theme), tries }
    theme = throwTheme(random)
  }
}
