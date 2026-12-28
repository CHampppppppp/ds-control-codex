// The App localises its catalogue before it sends it (Sources/DSConfig, `app.config.*`). The fixture is written in
// Chinese, so in another language the preview puts the same words of the dictionary over it.
import type { Catalog, SystemGesture } from '../contracts'
import { currentLanguage, sourceLanguage, tables } from '../i18n'

export function inCurrentLanguage(catalog: Catalog & { systemGestures: SystemGesture[] }) {
  const words = tables[currentLanguage()]
  if (currentLanguage() === sourceLanguage || !words) return catalog
  // A name with no key of its own here: the App's entry with the same Chinese words.
  const source = Object.entries(tables[sourceLanguage] ?? {}).filter(([key]) => key.startsWith('app.config.'))
  const same = (label: string) => words[source.find(([, text]) => text === label)?.[0] ?? ''] ?? label
  const named = <T extends { id: string; label: string }>(item: T): T => ({ ...item, label: words[`app.config.catalog.${item.id}.name`] ?? same(item.label) })
  return Object.assign(catalog, {
    actions: catalog.actions.map(named), baseSlots: catalog.baseSlots.map(named), macroSlots: catalog.macroSlots.map(named),
    parameters: catalog.parameters.map(row => ({ ...row, label: words[`app.config.input.${row.path}.label`] ?? same(row.label) })),
    settings: catalog.settings?.map(row => ({ ...row, label: words[`app.config.${row.path.replace(/^parameters\./, 'input.')}.label`] ?? same(row.label),
      ...row.options && { options: row.options.map(option => typeof option === 'object' ? { ...option, label: same(option.label) } : option) } })),
    systemGestures: catalog.systemGestures.map(gesture => {
      const key = `app.config.input.gesture.${gesture.action.replace(/^system_|:.*$/g, '')}`
      return { ...gesture, label: words[`${key}.name`] ?? gesture.label, description: words[`${key}.hint`] ?? gesture.description }
    }),
  })
}
