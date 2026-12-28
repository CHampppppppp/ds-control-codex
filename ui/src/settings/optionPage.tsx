// TASTE-507/508 · what an 「选项 + 情境」 settings page is built from: a setting's option row (and its item for the
// context panel), a row that goes one layer in, and 「更多」. Each registers its item while the page's JSX is built, so
// the items are in page order (the panel starts on the first row).
import { Fragment, type ReactNode } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { LayerRow, OptionGroup, RareRows, folds, type ContextItem } from '../blocks'
import { t } from '../i18n'
import { useParameterRow } from './ParameterCard'
import { useSettingRow } from './SettingRows'
import { layerItem, settingItem } from './context'

export interface OptionPage {
  /** The context panel's items, by `setting`; give them to `SettingsColumn`'s `context` after the page is built. */
  items: Record<string, ContextItem>
  /** Whether the native catalog has this path (`parameters.<name>`, or a `catalog.settings` path). */
  has: (path: string) => boolean
  /** A setting's row and its item; nothing when the native catalog does not have it. */
  option: (path: string, diagram?: string) => ReactNode
  /** A row that goes one layer in. `value`: what the row shows on its right (a count, 「无」). */
  layer: (key: string, title: string, content: ReactNode, value?: ReactNode, diagram?: string) => ReactNode
  /** 「更多」 with these paths; nothing when none of them is in the catalog. Folded only by the rule of `folds` (R3-17: at
   *  least four of them, on a page whose rows would not all fit); otherwise they are listed by `rest`. */
  more: (key: string, paths: string[]) => ReactNode
  /** UI-0.6.1: every rare row of the page that is not folded, in one 「不常用」 group: the page's last thing, never between
   *  the groups. `own`: rare rows the page draws itself. Nothing when there are none. */
  rest: (...own: ReactNode[]) => ReactNode
}

interface Tally { rows: number; rare: { key: string; count: number; rows: ReactNode }[] }
/** 「更多」, decided once the whole page has been counted (it renders after the page's JSX is built). */
function MoreRows({ tally, setting, count, children }: { tally: Tally; setting: string; count: number; children: ReactNode }) {
  return folds(count, tally.rows) ? <RareRows setting={setting} count={count} pageRows={tally.rows}>{children}</RareRows> : null
}
/** The rare rows `MoreRows` did not fold, and the page's own. */
function RestRows({ tally, own }: { tally: Tally; own: ReactNode[] }) {
  const open = tally.rare.filter(item => !folds(item.count, tally.rows))
  if (!open.length && !own.length) return null
  return <OptionGroup title={t('settings.rare.title')}>{open.map(item => <Fragment key={item.key}>{item.rows}</Fragment>)}{own}</OptionGroup>
}

/** Call once per render, before the page's JSX; null until the draft and the envelope are there. */
export function useOptionPage(model: DSControlModel): OptionPage | null {
  const parameter = useParameterRow(model), setting = useSettingRow(model)
  if (!model.draft || !model.envelope) return null
  const catalog = model.envelope.catalog
  const items: Record<string, ContextItem> = {}
  // Every row the page asks for, folded or not: what 「更多」 decides by.
  const tally: Tally = { rows: 0, rare: [] }
  const has = (path: string) => path.startsWith('parameters.')
    ? catalog.parameters.some(entry => `parameters.${entry.path}` === path)
    : !!catalog.settings?.some(entry => entry.path === path)
  const option = (path: string, diagram?: string): ReactNode => {
    if (!has(path)) return null
    tally.rows++
    items[path] = settingItem(model, path, diagram)
    return path.startsWith('parameters.') ? parameter(path.slice('parameters.'.length)) : setting(path)
  }
  const layer = (key: string, title: string, content: ReactNode, value?: ReactNode, diagram?: string) => {
    tally.rows++
    items[key] = layerItem(key, diagram)
    return <LayerRow key={key} setting={key} title={title} value={value}>{content}</LayerRow>
  }
  const more = (key: string, paths: string[]) => {
    const here = paths.filter(has)
    if (!here.length) return null
    items[key] = layerItem(key, undefined, here.length)
    const rows = here.map(path => option(path))
    tally.rare.push({ key, count: here.length, rows })
    return <MoreRows key={key} tally={tally} setting={key} count={here.length}>{rows}</MoreRows>
  }
  const rest = (...own: ReactNode[]) => {
    const rows = own.filter(Boolean)
    tally.rows += rows.length
    return <RestRows tally={tally} own={rows} />
  }
  return { items, has, option, layer, more, rest }
}
