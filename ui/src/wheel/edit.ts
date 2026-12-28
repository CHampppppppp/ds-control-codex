import { encodeOpenAction, pruneBindings, selectedAction, type BindingSelection } from '../bindings'
import type { Config, WheelCell } from '../contracts'
import { removeWheelCell } from '../core/profiles'
import type { WheelSlot } from '../core/wheel'
import { t } from '../i18n'
import { isSymbol } from './symbol'

/** Where a droplet lives: a first-level slot, or a slot inside the folder at `slot`. */
export interface WheelPlace { slot: WheelSlot; inner: WheelSlot | null }
export const placePath = ({ slot, inner }: WheelPlace) => inner ? `wheel.${slot}.folder.${inner}` : `wheel.${slot}`
export const cellAt = (config: Config, { slot, inner }: WheelPlace): WheelCell | undefined =>
  inner ? config.wheel?.[slot]?.folder?.[inner] : config.wheel?.[slot]

/** Same rules as the app: a known symbol (TB-04), a 1–40 character name. Returns why not, or null. */
export function cellProblem(symbol: string, name: string): string | null {
  if (!isSymbol(symbol)) return t('wheel.droplet.symbol.error')
  const trimmed = name.trim()
  if (!trimmed || [...trimmed].length > 40) return t('wheel.droplet.name.error')
  return null
}

/** What a droplet does: an action from the picker, opening an app / link / file, or a folder (first level only). */
export type WheelContent = BindingSelection | 'folder' | { open: string }

/** Writes one droplet; an existing folder keeps its contents. */
export function putWheelCell(config: Config, place: WheelPlace, symbol: string, name: string, content: WheelContent): Config {
  const problem = cellProblem(symbol, name)
  if (problem) throw new Error(problem)
  const next = structuredClone(config), old = cellAt(config, place)
  const cell: WheelCell = { symbol, name: name.trim() }
  if (content === 'folder') {
    if (place.inner) throw new Error(t('wheel.folder.nested.error'))
    cell.folder = old?.folder ?? {}
  } else if ('open' in content) {
    cell.action = encodeOpenAction(content.open.trim())
  } else {
    const action = selectedAction(next, content, old?.action)
    if (action === 'none') throw new Error(t('wheel.action.missing.error'))
    cell.action = action
  }
  const wheel = next.wheel ?? {}
  if (place.inner) {
    const parent = wheel[place.slot]
    if (!parent?.folder) throw new Error(t('wheel.folder.missing.error'))
    parent.folder[place.inner] = cell
  } else wheel[place.slot] = cell
  next.wheel = wheel
  return pruneBindings(next)
}

export const dropWheelCell = (config: Config, place: WheelPlace): Config => pruneBindings(removeWheelCell(config, placePath(place)))
