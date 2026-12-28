// TASTE-101: colour arithmetic for the theme model. Pure functions over `#rrggbb` strings, no DOM.
// Ported from the script of docs/design-mock.html so derived values match the mock exactly.

export type Rgb = [number, number, number]

const hexPattern = /^#[0-9a-f]{6}$/i

export const isHex = (color: string): boolean => hexPattern.test(color)

export const rgb = (color: string): Rgb => [1, 3, 5].map(i => parseInt(color.slice(i, i + 2), 16)) as Rgb

export const hex = (values: readonly number[]): string =>
  '#' + values.map(v => Math.round(Math.min(255, Math.max(0, v))).toString(16).padStart(2, '0')).join('')

/** `a` moved `share` of the way to `b` (0 is `a`, 1 is `b`), like CSS `color-mix(in srgb, b share, a)`. */
export const mix = (a: string, b: string, share: number): string => {
  const to = rgb(b)
  return hex(rgb(a).map((v, i) => v + (to[i] - v) * share))
}

export const alpha = (color: string, a: number): string => `rgba(${rgb(color).join(',')},${a})`

/** WCAG relative luminance. */
export const lum = (color: string): number => {
  const [r, g, b] = rgb(color).map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4 })
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

/** WCAG contrast ratio, 1…21. */
export const contrast = (a: string, b: string): number => {
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x)
  return (hi + 0.05) / (lo + 0.05)
}

/** The option with the highest contrast against `on`; the first wins a tie. */
export const best = (on: string, options: readonly string[]): string =>
  options.reduce((pick, option) => contrast(option, on) > contrast(pick, on) ? option : pick)

/** CIE L*a*b* (D65) of a colour. */
export const lab = (color: string): [number, number, number] => {
  const [r, g, b] = rgb(color).map(v => { v /= 255; return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4 })
  const f = (t: number) => t > 216 / 24389 ? Math.cbrt(t) : (24389 / 27 * t + 16) / 116
  const x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047), y = f(0.2126 * r + 0.7152 * g + 0.0722 * b), z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
  return [116 * y - 16, 500 * (x - y), 200 * (y - z)]
}

/** How different two colours look (CIE76 ΔE): about 2 is just noticeable, 100 is black against white. Unlike contrast it counts hue. */
export const distance = (a: string, b: string): number => {
  const [p, q] = [lab(a), lab(b)]
  return Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2])
}

export const BLACK = '#000000'
export const WHITE = '#ffffff'

/** Contrast every text laid on a colour block must reach (WCAG AA body text). */
export const READABLE = 4.5

/**
 * REFIT: light text on a saturated colour (red, blue, violet) reaches this and wins over dark text, whatever the ratio
 * says. The WCAG formula undervalues light text on such grounds: on a red slab it prefers black (4.96 against white's
 * 4.24), and black on red is the pair that is hard to read. 3.5 sits between WCAG's floor for large text (3) and for
 * body text (4.5): 红线's slab and 混凝土's 光 take white; 晴空's orange 警 (3.3) keeps the dark text of the mock.
 */
export const LIGHT_READABLE = 3.5
/** A ground counts as saturated from this chroma (CIE L*a*b*): the theme's reds, blues and violets; not greys, not near-blacks. */
const SATURATED = 40
const saturated = (color: string): boolean => { const [, a, b] = lab(color); return Math.hypot(a, b) >= SATURATED }
/** Whether light text is what a ground wants: it is saturated, and white reaches {@link LIGHT_READABLE} on it. */
export const wantsLight = (on: string): boolean => saturated(on) && contrast(WHITE, on) >= LIGHT_READABLE

/**
 * Text for a colour block. On a saturated ground that white can be read on: the lightest of `options` that reaches
 * {@link READABLE}, or white. Otherwise the best of `options`, and pure black or white when none of them reaches
 * {@link READABLE} (one of the two always does: the worst case is √21 ≈ 4.58). The result is always readable.
 */
export const readable = (on: string, options: readonly string[]): string => {
  if (wantsLight(on)) {
    const own = options.filter(option => lum(option) > lum(on) && contrast(option, on) >= READABLE)
    return own.length ? best(on, own) : WHITE
  }
  const pick = best(on, options)
  return contrast(pick, on) >= READABLE ? pick : best(on, [BLACK, WHITE])
}
/** Whether `text` on `on` is one of the pairs {@link readable} hands out. */
export const reads = (text: string, on: string): boolean =>
  contrast(text, on) >= READABLE || (wantsLight(on) && lum(text) > lum(on) && contrast(text, on) >= LIGHT_READABLE)
