import type { DSControlModel } from '../hooks/useDSControl'
import { Sections, SettingsColumn, useSection, useSlab, type SlabPlace } from '../blocks'
import { RemindersPanel } from './RemindersPanel'
import { t } from '../i18n'
import { tabResetBlocks } from '../reset/blocks'
import { columns, settingsBar, settingsSections, settingsTabs, type SettingsSection, type SettingsTab } from '../settings/registry'

/**
 * 设置分四组，L2 / R2 翻。What each group holds comes from `settings/sections/*.tsx` (`settings/registry.ts`); this file
 * only lays them out. UNIFY: every group is the shared 设置列 layout — its cards fill the width in as many columns as
 * fit; a `wide` section (the alarms) takes the whole row.
 */
/** TASTE-401：提醒成了自己的一页，设置里不再有这一组。 */
const settingsPageTabs = settingsTabs.filter(tab => tab !== 'reminders')
const panelOf = (model: DSControlModel, sections: SettingsSection[], tab: SettingsTab) => {
  const { left, right } = columns(sections, tab)
  // TASTE-507: a tab that is one 「选项 + 情境」 page draws its own layout.
  const whole = [...left, ...right].find(item => item.page)
  if (whole) return <>{whole.render(model)}</>
  return <SettingsColumn>{[...left, ...right].map(item => <div key={item.id} className="b-settings-item" data-section={item.id} data-wide={item.wide || undefined}>{item.render(model)}</div>)}</SettingsColumn>
}

/**
 * 提醒页（TASTE-401、513）：闹钟的清单和选中的那个闹钟（RemindersPanel）；原来设置里「提醒」那一组的其余各节（间隔、音量、休眠）
 * 从清单最后一行「通用」打开。
 */
export function RemindersView({ model, sections = settingsSections }: { model: DSControlModel; sections?: SettingsSection[] }) {
  if (!model.draft || !model.envelope) return null
  return <RemindersPanel model={model} general={panelOf(model, sections, 'reminders')} />
}

/** Mounted while a tab with a place of its own for the slab is shown (every tab's page stays mounted, so the page cannot say it). */
function TabSlab({ place }: { place: SlabPlace }) { useSlab(place); return null }

export function SettingsView({ model, sections = settingsSections }: { model: DSControlModel; sections?: SettingsSection[] }) {
  const [section, setSection] = useSection(settingsBar, settingsPageTabs)
  if (!model.draft || !model.envelope) return null
  const panel = (tab: SettingsTab) => panelOf(model, sections, tab)
  const slab = sections.find(item => item.tab === section && item.slab)?.slab
  return <>{slab && <TabSlab place={slab} />}<Sections label={t('settings.tabs.label')} sections={settingsPageTabs.map(id => ({ id, name: t.of('settings.tab', `${id}.name`) }))} value={section} onChange={setSection}
    reset={{ label: t('topbar.defaults.action'), disabled: model.busy || tabResetBlocks[section].length === 0, onReset: tab => void model.resetAsking(tabResetBlocks[tab]) }}
    panels={Object.fromEntries(settingsPageTabs.map(tab => [tab, panel(tab)])) as Record<SettingsTab, ReturnType<typeof panel>>} /></>
}
