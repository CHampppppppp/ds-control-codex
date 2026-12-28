// HOP-WHEEL: the computers of 多机切换 as a wheel: each stands where the person put it. The wheel in 设置 › 多机切换 and
// the inside of a loadout's 「多机切换」 droplet are the same picture (native draws it too: `HopWheel.swift`).
import type { Config, HopComputer } from '../contracts'
import { mainWheel, type WheelCells, type WheelDroplet } from '../contracts/wheel'
import { slotLayout, type SlotCount, type WheelSlot } from '../core/wheel'
import type { DropletCell } from './Droplets'
import { cellsWrites, effectiveCells, wheelNames } from './wheels'
import { t } from '../i18n'

/** The droplet that opens them (`Action.computers`). */
export const computersAction = 'computers'
export const isComputers = (cell: WheelDroplet | undefined): boolean => cell?.action === computersAction
export const computersSymbol = 'monitor'
/** This computer included (`HopComputer.most`). */
export const mostComputers = 8
/** `HopComputer.places`: the six are all in the eight, so growing moves nobody. */
export const computerPlaces = (count: number): SlotCount => count > 6 ? 8 : 6
export const computerCells = (computers: readonly HopComputer[]): Partial<Record<WheelSlot, DropletCell>> =>
  Object.fromEntries(computers.map(computer => [computer.slot, { symbol: computer.symbol, name: computer.name, off: !computer.online }]))
/** They change places when `to` is taken. */
export const moved = (computers: readonly HopComputer[], from: WheelSlot, to: WheelSlot): HopComputer[] =>
  computers.map(computer => computer.slot === from ? { ...computer, slot: to } : computer.slot === to ? { ...computer, slot: from } : computer)

const inside = (cells: WheelCells): boolean => Object.values(cells).some(cell => isComputers(cell) || !!cell?.folder && inside(cell.folder))
/** Whether some loadout has the entry already. */
export const hasComputers = (config: Config): boolean => wheelNames(config).some(name => inside(effectiveCells(config, name, null)))
/** The writes that put the entry in the main loadout, down left as in the picture or on the first empty place; null: it is full. */
export function computersWrites(config: Config, slots: number): [string, unknown][] | null {
  const cells = effectiveCells(config, mainWheel, null), layout = slotLayout(slots)
  const at = ([...layout.filter(slot => slot === 'downLeft'), ...layout]).find(slot => !cells[slot])
  return at ? cellsWrites(config, mainWheel, null, { ...cells, [at]: { symbol: computersSymbol, name: t('settings.tab.handoff.name'), action: computersAction } }) : null
}
