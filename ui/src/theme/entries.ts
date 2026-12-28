// TASTE-601/602: every theme one can wear, as the appearance page and the editor list them.
import { useSyncExternalStore } from 'react'
import { t, type TextKey } from '../i18n'
import type { Theme } from './model'
import { presetById, presets } from './presets'
import { currentThemeId, subscribeTheme } from './current'
import { ownThemes, readOwn, type OwnTheme, type ThemeBlock } from './stored'

export interface ThemeEntry { id: string; name: string; theme: Theme; own: boolean }

export const lookOf = ({ angle, tex, colors }: OwnTheme): Theme => ({ shape: 'para', angle, tex, colors })

/** Every theme one can wear: the presets in their order, then the player's own by name. */
export function themeEntries(block: ThemeBlock | undefined): ThemeEntry[] {
  const mine = ownThemes(block)
  return [
    ...presets.map(preset => ({ id: preset.id, name: themeName(preset.id, block), theme: preset.theme, own: false })),
    ...Object.keys(mine).sort((a, b) => mine[a].name.localeCompare(mine[b].name)).map(id => ({ id, name: mine[id].name, theme: lookOf(mine[id]), own: true })),
  ]
}


/**
 * R3-10: a theme's name, the one way every place shows it. A preset's comes from the dictionary (so it follows the
 * language); one of the player's own is the name they saved; an id that is neither is shown as it is.
 */
export function themeName(id: string, block: ThemeBlock | undefined): string {
  const preset = presetById(id)
  if (preset) return t(preset.name as TextKey)
  return readOwn(id, block?.mine?.[id])?.name ?? id
}

/** R3-10: the name of the theme being worn right now (`current.ts`), re-rendering the moment it changes. */
export function useWornThemeName(block: ThemeBlock | undefined): string {
  const id = useSyncExternalStore(subscribeTheme, currentThemeId, currentThemeId)
  return themeName(id, block)
}
