// CFG-CORE: the settings page is put together from sections. Each section is one file in `settings/sections/`, saying
// which tab and column it sits in and where; this collects them (Vite's `import.meta.glob`), so a new section is one new
// file and `SettingsView` is never edited for it.
import type { ReactNode } from 'react'
import type { SlabPlace } from '../blocks'
import type { DSControlModel } from '../hooks/useDSControl'

export { openSettings, openSettingsEvent, type SettingsPlace } from './open'

/** TASTE-506/507：设置分五个小分页，L2 / R2 翻。`reminders` 不是设置的小分页：提醒页（`RemindersView`）借它的分区。 */
export const settingsTabs = ['controller', 'input', 'agent', 'handoff', 'general', 'reminders'] as const
/** The section bar's memory key (`rememberSection`) for the settings page. */
export const settingsBar = 'settings'
export type SettingsTab = (typeof settingsTabs)[number]

export interface SettingsSection {
  /** Unique; also the React key. */
  id: string
  tab: SettingsTab
  column: 'left' | 'right'
  /** Smaller first, within the column. */
  order: number
  /** With nothing in the right column, the tab uses the whole width for it (the alarms). */
  wide?: boolean
  render: (model: DSControlModel) => ReactNode
  /** TASTE-507: this section is the whole tab (an 「选项 + 情境」 page with its own layout); the tab holds nothing else. */
  page?: boolean
  /** With `page`: where the slab stands while its tab is shown; default: the settings page's. */
  slab?: SlabPlace
}

/** Sorted by tab, column and order; a repeated id is an error (two files claiming the same section). */
export function collect(sections: SettingsSection[]): SettingsSection[] {
  const seen = new Set<string>()
  for (const section of sections) {
    if (seen.has(section.id)) throw new Error(`settings section ${section.id} is defined twice`)
    seen.add(section.id)
  }
  return [...sections].sort((a, b) => settingsTabs.indexOf(a.tab) - settingsTabs.indexOf(b.tab)
    || (a.column === b.column ? 0 : a.column === 'left' ? -1 : 1) || a.order - b.order || a.id.localeCompare(b.id))
}

const modules = import.meta.glob<{ section: SettingsSection }>('./sections/*.tsx', { eager: true })
export const settingsSections: SettingsSection[] = collect(Object.values(modules).map(module => module.section))

/** One tab's sections, by column. */
export function columns(sections: SettingsSection[], tab: SettingsTab): { left: SettingsSection[]; right: SettingsSection[] } {
  const here = sections.filter(section => section.tab === tab)
  return { left: here.filter(section => section.column === 'left'), right: here.filter(section => section.column === 'right') }
}
