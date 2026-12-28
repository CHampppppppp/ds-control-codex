// TASTE-507 · what the context panel says about a setting (design.md §3.7: the sentence, the default and the range live
// there, not in the row). The sentence is the dictionary's `setting.<path>.about.hint`; the default comes from the
// shipped configuration (`envelope.defaults`) and the range from the native catalog, both read the way the row reads them.
import type { ContextItem } from '../blocks'
import type { DSControlModel } from '../hooks/useDSControl'
import { t } from '../i18n'
import { optionLabel } from './ParameterCard'
import { parameterUnit, settingValue, shownValue } from './SettingRows'

/** Up to two decimals, without trailing zeros: 0.4, 1600, 0.05. */
const number = (value: number) => String(Math.round(value * 100) / 100)

/** The sentence about a setting (or a row of the page's own: a layer, 「更多」), by its key. */
export const about = (key: string) => t.of('setting', `${key}.about.hint`)

/**
 * A setting's item, from `parameters.<name>` (the parameters) or a `catalog.settings` path. `diagram`: a registered
 * diagram's id. Unknown paths still get their sentence (the item is drawn by the page itself).
 */
export function settingItem(model: DSControlModel, path: string, diagram?: string): ContextItem {
  const catalog = model.envelope?.catalog, defaults = model.envelope?.defaults
  const item: ContextItem = { about: about(path), diagram }
  if (path.startsWith('parameters.')) {
    const parameter = catalog?.parameters.find(entry => `parameters.${entry.path}` === path)
    if (!parameter) return item
    const { unit, scale } = parameterUnit(parameter.path, parameter.label), value = defaults?.parameters[parameter.path]
    if (value !== undefined) item.default = typeof value !== 'number' ? shownValue(value) : parameter.options ? optionLabel(parameter, value) : `${number(value * scale)}${unit}`
    if (parameter.min != null && parameter.max != null && !parameter.options) item.range = `${number(parameter.min * scale)}–${number(parameter.max * scale)}${unit}`
    return item
  }
  const row = catalog?.settings?.find(entry => entry.path === path)
  if (!row) return item
  const { unit, scale } = parameterUnit(path, row.label), value = settingValue(defaults, path)
  if (value !== undefined) item.default = typeof value === 'number' ? `${number(value * scale)}${unit}` : shownValue(value, row.options?.find(option => option.value === value)?.label)
  if (row.kind === 'number' && row.min != null && row.max != null) item.range = `${number(row.min * scale)}–${number(row.max * scale)}${unit}`
  return item
}

/** The item of a row that goes one layer in: its sentence, and how many things are in there (「4 项」). */
export function layerItem(key: string, diagram?: string, count?: number): ContextItem {
  return { about: about(key), diagram, meta: count === undefined ? undefined : t('settings.more.count.label', { count }) }
}
