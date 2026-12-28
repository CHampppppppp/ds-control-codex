// TASTE-603: one theme as a short text to paste somewhere and back: `dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/晴空`.
// `1` is the format's version. The shape is always `para` now; a text made when there were trapezoids still reads, as a parallelogram.
// The eight values in design.md §3.9's order (形 斜度 质感, then 底 字 板 光 警), then the name,
// which is the rest of the text as written. Swift reads and writes the same text (`ThemeShare`, Configuration+Theme.swift),
// so a text from `dsctl theme export` pastes into the page and the other way round.
import { ANGLE_MAX, ANGLE_MIN, readShape, roles, shapes, textures, type Texture, type Theme } from './model'
import type { TextKey } from '../i18n'

export const SHARE_PREFIX = 'dstheme:'
export const SHARE_VERSION = 1
const NAME_LENGTH = 24

export function encodeTheme(name: string, theme: Theme): string {
  const angle = Number.isInteger(theme.angle) ? String(theme.angle) : String(Number(theme.angle.toFixed(2)))
  const colors = roles.map(role => theme.colors[role].replace('#', '').toLowerCase()).join('-')
  return `${SHARE_PREFIX}${SHARE_VERSION}/para/${angle}/${theme.tex}/${colors}/${name}`
}

export type Decoded = { ok: true; name: string; theme: Theme } | { ok: false; error: TextKey; values: Record<string, string | number> }

/** The text back into a name and eight values, or what is wrong with it (a dictionary key and its values). */
export function decodeTheme(input: string): Decoded {
  const fail = (error: TextKey, values: Record<string, string | number> = {}): Decoded => ({ ok: false, error, values })
  const text = input.trim()
  if (!text.startsWith(SHARE_PREFIX)) return fail('theme.share.prefix.error', { prefix: SHARE_PREFIX })
  const parts = text.slice(SHARE_PREFIX.length).split('/')
  const [version, shape, angleText, tex, colorText] = parts
  if (version !== String(SHARE_VERSION)) return fail('theme.share.version.error', { version: version ?? '', known: SHARE_VERSION })
  if (parts.length < 6) return fail('theme.share.parts.error')
  const name = parts.slice(5).join('/')
  if (readShape(shape) === null) return fail('theme.share.shape.error', { value: shape, options: shapes.join(', ') })
  const angle = Number(angleText)
  if (!/^-?\d+(\.\d+)?$/.test(angleText) || angle < ANGLE_MIN || angle > ANGLE_MAX) return fail('theme.share.angle.error', { value: angleText, min: ANGLE_MIN, max: ANGLE_MAX })
  if (!textures.includes(tex as Texture)) return fail('theme.share.tex.error', { value: tex, options: textures.join(', ') })
  const colors = colorText.split('-')
  if (colors.length !== roles.length || colors.some(color => !/^[0-9a-fA-F]{6}$/.test(color))) return fail('theme.share.colors.error', { value: colorText })
  if (!name || name !== name.trim() || [...name].length > NAME_LENGTH || /\p{Cc}/u.test(name)) return fail('theme.share.name.error', { max: NAME_LENGTH })
  return {
    ok: true, name,
    theme: { shape: 'para', angle, tex: tex as Texture, colors: Object.fromEntries(roles.map((role, i) => [role, `#${colors[i].toLowerCase()}`])) as unknown as Theme['colors'] },
  }
}
