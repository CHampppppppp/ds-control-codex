import { profileTables } from './belongings'
import type { WheelSlot } from './wheel'
import { plansOut } from './keyPlans'
import type { Catalog, Config } from '../contracts'

/** Sections an app layer may override. Everything else (macros, menu texts, lock and idle) stays Global. */
export const layerSections = ['base', 'macro', 'triggers', 'returnGuard', 'parameters'] as const
// swapConfirm（✕ ○ 互换，PAD-NATIVE）只在 Global 设置，和 Swift 的 globalOnly 一致。
/**
 * DS Control's own Profile (TSK-PAD-NATIVE): the keys that drive this window. Its shipped interface keys
 * (`catalog.selfProfile.defaults`) are not in the file; the page lays them under the stored layer when a config
 * arrives (`withSelf`) and takes them out again before sending one (`withoutSelf`), so the file keeps only what changed.
 */
export const selfApp = 'com.lunar13737.ds-control'
type SelfProfile = Catalog['selfProfile']
export function withSelf(config: Config, self: SelfProfile): Config {
  if (!self) return config
  const next = structuredClone(config), layer = { ...next.apps?.[self.id] } as Tree
  layer.base = { ...self.defaults.base, ...layer.base as Tree }
  next.apps = { ...next.apps, [self.id]: layer }
  return next
}
export function withoutSelf(config: Config, self: SelfProfile): Config {
  const layer = self && config.apps?.[self.id] as Tree | undefined
  if (!self || !layer) return config
  const next = structuredClone(config), own = { ...layer }, base = { ...own.base as Tree }
  for (const [slot, action] of Object.entries(self.defaults.base ?? {})) if (base[slot] === action) delete base[slot]
  if (Object.keys(base).length) own.base = base; else delete own.base
  const apps = { ...next.apps }
  if (Object.keys(own).length) apps[self.id] = own; else delete apps[self.id]
  if (Object.keys(apps).length) next.apps = apps; else delete next.apps
  return next
}
export const globalOnlyParameters = ['idleSleepMinutes', 'lockScreenOnLock', 'standReminderMinutes', 'waterReminderMinutes', 'workdayStart', 'workdayEnd', 'reminderVolume', 'swapConfirm']
export const bindingSections = ['base', 'macro', 'triggers', 'returnGuard'] as const
type Layer = Record<string, unknown>
type Tree = Record<string, unknown>

const canonical = (value: unknown): string => value && typeof value === 'object' && !Array.isArray(value)
  ? `{${Object.keys(value).sort().map(key => `${JSON.stringify(key)}:${canonical((value as Tree)[key])}`).join(',')}}`
  : JSON.stringify(value)
export const same = (a: unknown, b: unknown): boolean => canonical(a) === canonical(b)

/** True when `path` (e.g. `base.cross`, `parameters.cursorSpeed`) is written into the app layer rather than Global. */
export function inLayer(path: string): boolean {
  const [section, name] = path.split('.')
  return (layerSections as readonly string[]).includes(section) && !(section === 'parameters' && globalOnlyParameters.includes(name))
}

function read(tree: unknown, parts: string[]): unknown {
  return parts.reduce<unknown>((node, part) => node && typeof node === 'object' ? (node as Tree)[part] : undefined, tree)
}

/** Issue 32: the app's profile is turned off (kept, but Global applies there). */
export const profileOff = (config: Config | null | undefined, app: string | null | undefined): boolean => !!app && config?.apps?.[app]?.enabled === false
/** Turns it on or off; on is not written. An app with no profile stays without one. */
export function setProfileOn(config: Config, app: string, on: boolean): Config {
  const layer = config.apps?.[app]
  if (!layer || app === selfApp) return config
  const { enabled: _, ...own } = structuredClone(layer)
  return { ...config, apps: { ...config.apps, [app]: on ? own : { ...own, enabled: false } } }
}

/** Global with one app's layer laid over it: what the controller does in that app. */
export function effective(config: Config, app: string | null): Config {
  const layer = app ? config.apps?.[app] as Layer | undefined : undefined
  if (!layer) return config
  const next = structuredClone(config)
  for (const [section, value] of Object.entries(layer)) {
    if (section === 'enabled') continue   // the switch, not a setting; an off profile is still shown and edited as it is
    if (typeof value === 'string') (next as unknown as Tree)[section] = value   // returnGuard
    else (next as unknown as Tree)[section] = { ...((next as unknown as Tree)[section] as Tree ?? {}), ...(value as Tree) }
  }
  return next
}

/** The app layer stays a thin diff: a value equal to Global is removed instead of stored. */
export function writeLayer(config: Config, app: string, path: string, value: unknown): Config {
  const next = structuredClone(config), parts = path.split('.')
  const global = read(next, parts)
  next.apps = { ...next.apps, [app]: { ...next.apps?.[app] } }
  const layer = next.apps[app] as Tree
  if (same(value, global) && app !== selfApp) return removeLayer(next, app, path)
  let node = layer
  for (const part of parts.slice(0, -1)) node = (node[part] = { ...(node[part] as Tree ?? {}) }) as Tree
  node[parts[parts.length - 1]] = value
  return next
}

/** Back to Global for one item. */
export function removeLayer(config: Config, app: string, path: string): Config {
  const next = structuredClone(config), layer = next.apps?.[app] as Tree | undefined
  if (!layer) return next
  // DS Control: a base key left out of its layer is its interface key, not Global's, so 沿用全局 writes Global's action.
  if (app === selfApp && path.startsWith('base.')) { layer.base = { ...layer.base as Tree, [path.slice(5)]: read(next, path.split('.')) }; return next }
  const drop = (parts: string[]) => {
    const trail: Tree[] = [layer]
    for (const part of parts.slice(0, -1)) { const child = trail[trail.length - 1][part]; if (!child || typeof child !== 'object') return; trail.push(child as Tree) }
    delete trail[trail.length - 1][parts[parts.length - 1]]
    for (let i = trail.length - 1; i > 0; i--) if (Object.keys(trail[i]).length === 0) delete trail[i - 1][parts[i - 1]]
  }
  drop(path.split('.'))
  return next
}

export const overridden = (config: Config, app: string | null, path: string): boolean =>
  !!app && read(config.apps?.[app], path.split('.')) !== undefined

/** Replace `to`'s bindings with `from`'s (`null` = Global, i.e. clear them). Parameters stay as they are. */
export function copyBindings(config: Config, from: string | null, to: string): Config {
  const next = structuredClone(config), source = from ? next.apps?.[from] as Tree ?? {} : {}
  const target: Tree = { ...next.apps?.[to] }
  for (const section of bindingSections) {
    if (source[section] === undefined) delete target[section]
    else target[section] = structuredClone(source[section])
  }
  next.apps = { ...next.apps, [to]: target }
  return next
}

function table(config: Tree, path: readonly string[]): Tree | undefined {
  return path.reduce<Tree | undefined>((node, key) => node?.[key] as Tree | undefined, config)
}
function withTable(config: Tree, path: readonly string[], update: (entries: Tree) => void) {
  const [head, inner] = path
  const parent = inner ? { ...(config[head] as Tree | undefined) } : config
  const entries = { ...(inner ? parent[inner] : config[head]) as Tree | undefined }
  update(entries)
  const key = inner ?? head
  if (Object.keys(entries).length) parent[key] = entries; else delete parent[key]
  if (inner) { if (Object.keys(parent).length) config[head] = parent; else delete config[head] }
}
/** A new profile for `to` with everything `from`'s has (`from` null: an empty one, which is Global until changed). It starts on. */
export function copyProfile(config: Config, from: string | null, to: string): Config {
  const next = structuredClone(config) as unknown as Tree
  for (const path of profileTables) {
    const own = from ? table(next, path)?.[from] : undefined
    if (path.length === 1) withTable(next, path, entries => { entries[to] = own === undefined ? {} : structuredClone(own) })
    else if (own !== undefined) withTable(next, path, entries => { entries[to] = structuredClone(own) })
    else if (table(next, path)?.[to] !== undefined) withTable(next, path, entries => { delete entries[to] })
  }
  return setProfileOn(next as unknown as Config, to, true)
}
/** Without `app`'s profile: everything that belongs to it (`belongings.ts`) goes. */
export function removeProfile(config: Config, app: string): Config {
  const next = structuredClone(config) as unknown as Tree
  for (const path of profileTables) if (table(next, path)?.[app] !== undefined) withTable(next, path, entries => { delete entries[app] })
  return next as unknown as Config
}
/** The same profile, used by another app: `from`'s entries go to `to`, and `from` goes back to Global. */
export function moveProfile(config: Config, from: string, to: string): Config {
  return removeProfile(setProfileOn(copyProfile(config, from, to), to, !profileOff(config, from)), from)
}

/** The exported file: one app's layer and nothing else. */
export interface ProfileFile { dsControlProfile: 1; app: string; name: string; layer: Layer }
export function profileFile(config: Config, app: string, name: string): ProfileFile {
  return { dsControlProfile: 1, app, name, layer: structuredClone(config.apps?.[app] ?? {}) }
}
export function readProfileFile(value: unknown): ProfileFile | null {
  const file = value as ProfileFile | null
  if (!file || typeof file !== 'object' || file.dsControlProfile !== 1 || typeof file.app !== 'string' || !file.app ||
      !file.layer || typeof file.layer !== 'object' || Array.isArray(file.layer)) return null
  if (Object.entries(file.layer).some(([section, item]) => section === 'enabled' ? typeof item !== 'boolean' : !(layerSections as readonly string[]).includes(section))) return null
  return { dsControlProfile: 1, app: file.app, name: typeof file.name === 'string' ? file.name : file.app, layer: file.layer }
}

/** Design 16: the whole setup as a file. It holds only what differs from the defaults, so a newer version's defaults still apply. */
export interface ConfigFile { dsControlConfig: 1; config: Tree }
const plain = (value: unknown): value is Tree => !!value && typeof value === 'object' && !Array.isArray(value)
function differences(value: Tree, base: Tree): Tree {
  const out: Tree = {}
  for (const [key, item] of Object.entries(value)) {
    const was = base[key]
    if (plain(item) && plain(was)) { const inner = differences(item, was); if (Object.keys(inner).length) out[key] = inner }
    else if (JSON.stringify(item) !== JSON.stringify(was)) out[key] = structuredClone(item)
  }
  return out
}
function overlay(base: Tree, value: Tree): Tree {
  const out = structuredClone(base)
  for (const [key, item] of Object.entries(value)) out[key] = plain(item) && plain(out[key]) ? overlay(out[key] as Tree, item) : structuredClone(item)
  return out
}
export const configFile = (config: Config, defaults: Config): ConfigFile =>
  ({ dsControlConfig: 1, config: differences(plansOut(config) as unknown as Tree, defaults as unknown as Tree) })
/** The full configuration a file describes, or null when it is not a whole-setup file. Checked like any edit when applied. */
export function readConfigFile(value: unknown, defaults: Config): Config | null {
  if (!plain(value) || value.dsControlConfig !== 1 || !plain(value.config)) return null
  return overlay(defaults as unknown as Tree, value.config) as unknown as Config
}

/** Every place `config` binds `action`: in Global (`app` null) or an app layer, as `section.slot` or `returnGuard`. */
export function macroUses(config: Config, action: string): { app: string | null; path: string }[] {
  const uses: { app: string | null; path: string }[] = []
  const scan = (tree: Tree | undefined, app: string | null) => {
    for (const section of ['base', 'macro', 'triggers'])
      for (const [slot, value] of Object.entries((tree?.[section] ?? {}) as Tree)) if (value === action) uses.push({ app, path: `${section}.${slot}` })
    if (tree?.returnGuard === action) uses.push({ app, path: 'returnGuard' })
  }
  scan(config as unknown as Tree, null)
  // TSK-WHEEL: the skill wheel (Global only), as `wheel.up` or `wheel.downLeft.folder.up`.
  for (const [slot, cell] of Object.entries(config.wheel ?? {})) {
    if (cell?.action === action) uses.push({ app: null, path: `wheel.${slot}` })
    for (const [inner, item] of Object.entries(cell?.folder ?? {})) if (item?.action === action) uses.push({ app: null, path: `wheel.${slot}.folder.${inner}` })
  }
  for (const [app, layer] of Object.entries(config.apps ?? {})) scan(layer as Tree, app)
  return uses
}

/** Removes a user macro. Global bindings to it become 停用; an app's override of it goes back to Global. */
export function removeMacro(config: Config, action: string): Config {
  let next = structuredClone(config)
  delete next.macros[action]
  for (const { app, path } of macroUses(next, action)) {
    if (path.startsWith('wheel.')) { next = removeWheelCell(next, path); continue }   // the droplet goes; the wheel never holds 停用
    const [section, slot] = path.split('.')   // trigger keys and slots contain no dots
    if (app) next = removeLayer(next, app, path)
    else if (section === 'returnGuard') delete next.returnGuard
    else if (section === 'triggers') delete next.triggers![slot]
    else (next as unknown as Record<string, Tree>)[section][slot] = 'none'
  }
  return next
}

/** Takes one droplet out of the wheel (`wheel.up`, `wheel.up.folder.down`); an empty wheel or folder disappears. */
export function removeWheelCell(config: Config, path: string): Config {
  const next = structuredClone(config), [, slot, , inner] = path.split('.') as [string, WheelSlot, string, WheelSlot | undefined]
  const wheel = next.wheel ?? {}
  if (inner) { const folder = wheel[slot]?.folder; if (folder) delete folder[inner] }
  else delete wheel[slot]
  if (Object.keys(wheel).length) next.wheel = wheel; else delete next.wheel
  return next
}
