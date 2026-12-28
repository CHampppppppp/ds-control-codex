// Opening 设置 from elsewhere. Its own file: the sections use it too, and `registry.ts` collects the sections.
import type { SettingsTab } from './registry'

/** Opens 设置 at a group from another page; `wheel` is the 装备栏 page itself; `memo` and `reminders.general` are the settings those two pages keep. */
export type SettingsPlace = SettingsTab | 'wheel' | 'memo' | 'reminders.general'
/** `detail`: a `SettingsPlace`. */
export const openSettingsEvent = 'ds-open-settings'
export const openSettings = (place: SettingsPlace) => { window.dispatchEvent(new CustomEvent(openSettingsEvent, { detail: place })) }
