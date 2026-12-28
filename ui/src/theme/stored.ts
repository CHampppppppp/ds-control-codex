// TASTE-105: the theme stored in config.json (`theme`, Sources/DSConfig/Configuration+Theme.swift). Native sends the
// one to wear with every status (`Snapshot.theme`); the page wears it at once, without a reload, and a switch after the
// first plays a voice-coil cue. A switch from the page, `dsctl theme use` or 撤销 all arrive the same way.
import { isHex } from './color'
import { ANGLE_MAX, ANGLE_MIN, normalize, readShape, roles, textures, type Theme } from './model'
import { defaultPreset, presetById } from './presets'
import { setCurrentTheme } from './current'

/** The theme to wear: a preset's id or one of the player's own, and its eight values. */
export interface StoredTheme { id: string; theme: Theme }
/** One of the player's own themes as config.json holds it. */
export interface OwnTheme extends Theme {
  name: string
  /** TASTE-602: the theme it was copied from, for 恢复 (absent for an imported one). */
  from?: string
}
/** config.json's optional `theme` block. Absent: 晴空, no themes of one's own. */
export interface ThemeBlock { current?: string; mine?: Record<string, OwnTheme> }

export const isTheme = (value: unknown): value is Theme => {
  const theme = value as Theme | null
  return !!theme && typeof theme === 'object' && readShape(theme.shape) !== null && textures.includes(theme.tex)
    && typeof theme.angle === 'number' && Number.isFinite(theme.angle)
    && !!theme.colors && roles.every(role => typeof theme.colors[role] === 'string' && isHex(theme.colors[role]))
}

/**
 * ST-05: one own theme as the page can show it, whatever the block holds. Native code checks `config.json` before it is
 * used (Configuration+Theme.swift refuses a wrong value and keeps what was running), so this only matters for a block that
 * did not pass it (an older native side, the preview): a value that is missing or wrong is taken from the preset the
 * theme was copied from (else 晴空), the others are kept as they are. Null: not a theme at all.
 */
export function readOwn(id: string, value: unknown): OwnTheme | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null
  const given = value as Partial<OwnTheme>
  const from = typeof given.from === 'string' ? given.from : undefined
  const base = ((from && presetById(from)) || defaultPreset).theme
  const colors = (given.colors && typeof given.colors === 'object' ? given.colors : {}) as Partial<Theme['colors']>
  const color = (role: keyof Theme['colors']) => { const own = colors[role]; return typeof own === 'string' && isHex(own) ? own.toLowerCase() : base.colors[role] }
  return {
    name: typeof given.name === 'string' && given.name.trim() ? given.name : id,
    shape: 'para',
    angle: typeof given.angle === 'number' && Number.isFinite(given.angle) ? Math.min(ANGLE_MAX, Math.max(ANGLE_MIN, given.angle)) : base.angle,
    tex: textures.find(tex => tex === given.tex) ?? base.tex,
    colors: { paper: color('paper'), ink: color('ink'), slab: color('slab'), acid: color('acid'), alert: color('alert') },
    ...from ? { from } : {},
  }
}
/** ST-05: the player's own themes in a block, each read with {@link readOwn}. */
export function ownThemes(block?: ThemeBlock | null): Record<string, OwnTheme> {
  const all: Record<string, OwnTheme> = {}
  for (const [id, value] of Object.entries(block?.mine ?? {})) { const theme = readOwn(id, value); if (theme) all[id] = theme }
  return all
}

/** The theme a `theme` block names; 晴空 when it names none it has. */
export function storedTheme(block?: ThemeBlock | null): StoredTheme {
  const id = block?.current ?? defaultPreset.id
  const preset = presetById(id)
  if (preset) return { id, theme: preset.theme }
  const own = readOwn(id, block?.mine?.[id])
  if (own) { const { angle, tex, colors } = own; return { id, theme: { shape: 'para', angle, tex, colors } } }
  return { id: defaultPreset.id, theme: defaultPreset.theme }
}

/**
 * Wears each stored theme it is handed. The first only sets what the page starts in; every later change plays `cue`
 * (the voice coils, design.md: every feedback has a cue). The same theme again does nothing.
 * Returns whether the page played the cue.
 */
export function followStoredTheme(cue: () => void): (stored: StoredTheme | null | undefined) => boolean {
  let worn: string | null = null
  return stored => {
    if (!stored || !isTheme(stored.theme)) return false
    const key = stored.id + JSON.stringify(normalize(stored.theme))
    if (key === worn) return false
    const first = worn === null
    worn = key
    setCurrentTheme(stored.theme, stored.id)
    if (first) return false
    cue()
    return true
  }
}
