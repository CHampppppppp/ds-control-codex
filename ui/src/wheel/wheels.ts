// CFG-WHEEL: reading and writing every wheel (`config.wheels`), the main wheel's droplets (`config.wheel`, as before) and
// each app's droplets (`config.apps.<id>.wheels.<name>.cells`). Pure; the page applies what these return.
import type { Config } from '../contracts'
import {
  defaultSpec, mainWheel, maxWheels, titleMax, wheelName,
  type StoredWheel, type WheelCells, type WheelDroplet, type WheelSpec,
} from '../contracts/wheel'
import { slotLayout, type WheelSlot } from '../core/wheel'
import { isSymbol } from './symbol'
import { t } from '../i18n'

const stored = (config: Config): Record<string, StoredWheel> => (config.wheels ?? {}) as Record<string, StoredWheel>
type AppLayer = { wheels?: Record<string, { cells?: WheelCells }> }
const appLayer = (config: Config, app: string): AppLayer | undefined => (config.apps as Record<string, AppLayer> | undefined)?.[app]

/** Every wheel, the main one first, the rest by name (as the app orders them). */
export function wheelNames(config: Config): string[] {
  return [mainWheel, ...Object.keys(stored(config)).filter(name => name !== mainWheel).sort()]
}

/** A wheel's settings: its defaults with what the file says. */
export function specOf(config: Config, name: string): WheelSpec {
  const base = defaultSpec(name), own = stored(config)[name] ?? {}
  const { cells: _cells, timing, look, ...rest } = own
  return { ...base, ...rest, timing: { ...base.timing, ...timing }, look: { ...base.look, ...look } }
}

/** Global's droplets of a wheel. The main wheel's live in `wheel` (as before), or in `wheels.main.cells`. */
export function globalCells(config: Config, name: string): WheelCells {
  if (name === mainWheel) return (config.wheel as WheelCells | undefined) ?? stored(config)[mainWheel]?.cells ?? {}
  return stored(config)[name]?.cells ?? {}
}
/** An app's own droplets of a wheel (only the places it changes). */
export const appCells = (config: Config, app: string, name: string): WheelCells => appLayer(config, app)?.wheels?.[name]?.cells ?? {}

/** What a wheel shows in `app` (null: Global): Global's droplets, each place the app has replaced by its own. */
export function effectiveCells(config: Config, name: string, app: string | null): WheelCells {
  return app ? { ...globalCells(config, name), ...appCells(config, app, name) } : globalCells(config, name)
}
/** Apps that change some wheel's droplets. */
export function appsWithWheels(config: Config): string[] {
  return Object.entries((config.apps ?? {}) as Record<string, AppLayer>).filter(([, layer]) => layer?.wheels && Object.keys(layer.wheels).length).map(([id]) => id)
}

/** A wheel's settings as written: only what differs from its defaults; its droplets kept as they are. */
export function storedSpec(name: string, spec: WheelSpec, cells?: WheelCells): StoredWheel {
  const base = defaultSpec(name), out: StoredWheel = {}
  if (spec.title !== undefined && spec.title !== wheelLabel(name)) out.title = spec.title
  for (const key of ['open', 'confirm', 'confirmKey', 'sticks', 'slots', 'depth'] as const) if (spec[key] !== base[key]) (out as Record<string, unknown>)[key] = spec[key]
  const timing = diff(spec.timing, base.timing), look = diff(spec.look, base.look)
  if (timing) out.timing = timing
  if (look) out.look = look
  if (cells && Object.keys(cells).length) out.cells = cells
  return out
}
function diff<T extends object>(value: T, base: T): Partial<T> | undefined {
  const out: Partial<T> = {}
  for (const key of Object.keys(value) as (keyof T)[]) if (value[key] !== undefined && value[key] !== base[key]) out[key] = value[key]
  return Object.keys(out).length ? out : undefined
}

/** The writes that change a wheel's settings: `[path, value]` for `applyParameter`. */
export function settingsWrites(config: Config, name: string, spec: WheelSpec): [string, unknown][] {
  const writes: [string, unknown][] = []
  // At most one wheel opens with L2 + R2: choosing it for this one hands the others to gestures.
  if (spec.open === 'triggers')
    for (const other of wheelNames(config)) if (other !== name && specOf(config, other).open === 'triggers')
      writes.push([`wheels.${other}`, storedSpec(other, { ...specOf(config, other), open: 'gesture' }, stored(config)[other]?.cells)])
  writes.push([`wheels.${name}`, storedSpec(name, spec, stored(config)[name]?.cells)])
  return writes
}

/** Why a wheel's places or depth can't shrink to `spec`: the droplets that would be lost (Global's and every app's). */
export function shrinkProblem(config: Config, name: string, spec: Pick<WheelSpec, 'slots' | 'depth'>): string | null {
  const places = new Set<WheelSlot>(slotLayout(spec.slots))
  const scopes: [string, WheelCells][] = [[t('wheel.scope.global.name'), globalCells(config, name)], ...appsWithWheels(config).map(app => [app, appCells(config, app, name)] as [string, WheelCells])]
  for (const [scope, cells] of scopes) {
    const lost = (Object.keys(cells) as WheelSlot[]).filter(slot => !places.has(slot))
    if (lost.length) return t('wheel.shrink.slots.error', { scope, slots: lost.map(slot => slotNames[slot]).join(t('list.separator.label')) })
    if (deepest(cells) > spec.depth) return t('wheel.shrink.depth.error', { scope, depth: deepest(cells) })
  }
  return null
}
const deepest = (cells: WheelCells): number => Math.max(1, ...Object.values(cells).map(cell => cell?.folder ? 1 + deepest(cell.folder) : 1))

/** A name for a new wheel: `wheel-2`, `wheel-3` … (null: already the most there may be). */
export function newWheelName(config: Config): string | null {
  const names = wheelNames(config)
  if (names.length >= maxWheels) return null
  for (let n = 2; ; n++) if (!names.includes(`wheel-${n}`)) return `wheel-${n}`
}
export const validWheelName = (name: string) => wheelName.test(name)

/** Where a droplet lives: the folder path (outermost first), then its place. */
export type DropletPath = WheelSlot[]
export function dropletAt(cells: WheelCells, path: DropletPath): WheelDroplet | undefined {
  let here: WheelCells | undefined = cells, cell: WheelDroplet | undefined
  for (const slot of path) { cell = here?.[slot]; here = cell?.folder }
  return cell
}
/** The level shown inside the folders `folders`. */
export function levelAt(cells: WheelCells, folders: DropletPath): WheelCells {
  let here = cells
  for (const slot of folders) here = here[slot]?.folder ?? {}
  return here
}
/** `cells` with the droplet at `path` replaced (undefined: removed). An emptied folder stays, as on the main wheel. */
export function putDroplet(cells: WheelCells, path: DropletPath, droplet: WheelDroplet | undefined): WheelCells {
  const next = structuredClone(cells)
  let here = next
  for (const slot of path.slice(0, -1)) {
    const parent = here[slot]
    if (!parent?.folder) throw new Error(t('wheel.folder.missing.error'))
    here = parent.folder
  }
  const last = path[path.length - 1]
  if (droplet) here[last] = droplet; else delete here[last]
  return next
}

/** The writes that save a wheel's droplets in Global or in an app (`[path, value]` for `applyParameter`). */
export function cellsWrites(config: Config, name: string, app: string | null, cells: WheelCells): [string, unknown][] {
  if (app) {
    // Bundle IDs have dots, so the app layer is written whole (only this wheel's droplets change).
    const apps = structuredClone(config.apps ?? {}) as Record<string, AppLayer & Record<string, unknown>>
    const layer = apps[app] ?? {}
    const wheels = { ...(layer.wheels ?? {}) }
    if (Object.keys(cells).length) wheels[name] = { cells }; else delete wheels[name]
    if (Object.keys(wheels).length) layer.wheels = wheels; else delete layer.wheels
    apps[app] = layer
    return [['apps', apps]]
  }
  if (name === mainWheel && !stored(config)[mainWheel]?.cells) return [['wheel', Object.keys(cells).length ? cells : undefined]]
  return [[`wheels.${name}`, storedSpec(name, specOf(config, name), cells)]]
}

/** The writes that delete a wheel (never the main one), with every app's droplets of it. */
export function deleteWrites(config: Config, name: string): [string, unknown][] {
  if (name === mainWheel) return []
  const writes: [string, unknown][] = [[`wheels.${name}`, undefined]]
  if (appsWithWheels(config).some(app => appLayer(config, app)?.wheels?.[name])) {
    const apps = structuredClone(config.apps ?? {}) as Record<string, AppLayer>
    for (const layer of Object.values(apps)) if (layer?.wheels?.[name]) { delete layer.wheels[name]; if (!Object.keys(layer.wheels).length) delete layer.wheels }
    writes.push(['apps', apps])
  }
  return writes
}

/** Same rules as the app: exactly one of a symbol (TB-04) or a picture, a 1–40 character name. */
export function dropletProblem(droplet: Pick<WheelDroplet, 'symbol' | 'image' | 'name'>): string | null {
  if (droplet.image) {
    if (!/^assets\/[^\0]+\.(png|svg)$/i.test(droplet.image)) return t('wheel.droplet.image.error')
  } else if (!isSymbol(droplet.symbol)) return t('wheel.droplet.symbol.error')
  const trimmed = droplet.name.trim()
  if (!trimmed || [...trimmed].length > 40) return t('wheel.droplet.name.error')
  return null
}

export const slotNames: Record<WheelSlot, string> = { up: t('wheel.slot.up.name'), upRight: t('wheel.slot.upRight.name'), right: t('wheel.slot.right.name'), downRight: t('wheel.slot.downRight.name'), down: t('wheel.slot.down.name'), downLeft: t('wheel.slot.downLeft.name'), left: t('wheel.slot.left.name'), upLeft: t('wheel.slot.upLeft.name') }

/**
 * ST-02 (STAGE design.md §4.2): the ring already shows where a cell is, so what is written beside it carries no
 * direction the app adds (上, 右上 …). The visible path is the open folders' names and then the droplet's own name,
 * exactly as the player wrote them (a droplet named 「右上」 stays 「右上」). A screen reader cannot see the ring: what
 * it says keeps the direction (`spokenPath`, `slotLabel`).
 */
export const folderTrail = (cells: WheelCells, folders: DropletPath): string[] =>
  folders.map((_, index) => dropletAt(cells, folders.slice(0, index + 1))?.name ?? '')
/** The visible path to a cell: its folders, then its name (or 未设置). Never a direction. */
export const visiblePath = (trail: readonly string[], name: string | undefined): string =>
  [...trail, name ?? t('wheel.cell.empty.title')].join(' · ')
/** For assistive technology only: the folders, then the cell's direction (names a picker's controls). */
export const spokenPath = (trail: readonly string[], slot: WheelSlot): string => [...trail, slotNames[slot]].join(' · ')
/** A ring cell's accessible name: its folders, its direction and what it holds. */
export const slotLabel = (trail: readonly string[], slot: WheelSlot, name: string | undefined): string =>
  name !== undefined ? t('wheel.slot.label', { slot: spokenPath(trail, slot), name }) : t('wheel.slot.empty.label', { slot: spokenPath(trail, slot) })
/** A wheel's default title: 主轮, or its name. */
export const wheelLabel = (name: string) => name === mainWheel ? t('wheel.main.name') : name
/** What a wheel is called on the page and on the 系统手势 card (「打开技能轮：…」): its title, else `wheelLabel`. */
export const wheelTitle = (config: Config, name: string): string => specOf(config, name).title ?? wheelLabel(name)
/** Every wheel's title, by name (for `system_wheel:<name>` in other pages). */
export const wheelTitles = (config: Config): Record<string, string> => Object.fromEntries(wheelNames(config).map(name => [name, wheelTitle(config, name)]))
/** Same rule as the app: 1–20 characters, no blank at either end (the field trims as it saves). */
export function titleProblem(title: string): string | null {
  const trimmed = title.trim()
  return trimmed && [...new Intl.Segmenter('zh', { granularity: 'grapheme' }).segment(trimmed)].length <= titleMax ? null : t('wheel.title.error', { max: titleMax })
}
/** The writes that rename a wheel: only its title changes (the default title clears it). */
export function renameWrites(config: Config, name: string, title: string): [string, unknown][] {
  const trimmed = title.trim(), spec = { ...specOf(config, name) }
  if (trimmed === wheelLabel(name)) delete spec.title; else spec.title = trimmed
  return [[`wheels.${name}`, storedSpec(name, spec, stored(config)[name]?.cells)]]
}
