// PROFILE-VIEW §18: each function's voice-coil feel (`haptics.bindings`, an App's own in `haptics.appBindings.<app>`) and
// each trigger's resting effect (`triggerEffects.global`, an App's own in `triggerEffects.apps.<app>`), as the native
// side reads them (Configuration+Haptics.swift `bindingFeel`, Configuration+Triggers.swift `resting(for:)`).
import type { Config } from '../contracts'
import type { EventSetting } from '../contracts/haptics'
import type { RestingEffects, TriggerEffectsBlock } from '../contracts/triggers'
import { pruneBindings } from '../bindings'
import { parseCombo, pathKey } from './combos'
import { removeProfile, selfApp } from './profiles'

export type Feels = Record<string, EventSetting>
export type Side = 'l2' | 'r2'
interface FeelsBlock { bindings?: Feels; appBindings?: Record<string, Feels>; events?: Record<string, EventSetting> }

/** The default light tap every function plays when it has no feel of its own. */
export const defaultFeelEvent = 'binding-fired'

const ownCueActions = new Set(['none', 'dictation', 'dictation_toggle', 'memo_record', 'keyboard_toggle', 'aida_toggle', 'handoff', 'computers'])
/** Actions whose own feedback is the cue (BindingFeel.ownCue): no default tap on top of it. */
export const hasOwnCue = (action: string) => ownCueActions.has(action) || action.startsWith('system_') || action.startsWith('pad_')

const feelsOf = (config: Config) => (config.haptics ?? {}) as FeelsBlock
const read = (tree: unknown, path: string): string | undefined =>
  path.split(/\.(.*)/s).slice(0, 2).reduce<unknown>((node, part) => node && typeof node === 'object' ? (node as Record<string, unknown>)[part] : undefined, tree) as string | undefined

/** The feel set at `place` in Global (`app` null) or in that App itself; undefined: none here. */
export function ownFeel(config: Config, place: string, app: string | null): EventSetting | undefined {
  const block = feelsOf(config)
  return app === null ? block.bindings?.[place] : block.appBindings?.[app]?.[place]
}
/** Whether `app` does what Global does at `place`, and so plays Global's feel when it has none of its own. */
export function followsGlobal(config: Config, place: string, app: string): boolean {
  const own = read(config.apps?.[app], place)
  return own === undefined || own === read(config, place)
}

/** Only what differs from the default: on, at strength 1, with the event table's cue. */
function trimmed(feel: EventSetting | undefined): EventSetting | undefined {
  if (!feel) return undefined
  if (feel.enabled === false) return { enabled: false }
  const next: EventSetting = {}
  if (feel.cue) next.cue = feel.cue
  if (feel.gain !== undefined && feel.gain !== 1) next.gain = feel.gain
  return Object.keys(next).length ? next : undefined
}
const put = <V>(table: Record<string, V> | undefined, key: string, value: V | undefined): Record<string, V> | undefined => {
  const next = { ...table }
  if (value === undefined) delete next[key]; else next[key] = value
  return Object.keys(next).length ? next : undefined
}
function withBlock(config: Config, update: (block: FeelsBlock) => void): Config {
  const next = structuredClone(config), had = !!next.haptics, block = (next.haptics ?? {}) as FeelsBlock
  update(block)
  for (const key of ['bindings', 'appBindings'] as const) if (block[key] === undefined) delete block[key]
  if (had || Object.keys(block).length) next.haptics = block as Record<string, unknown>
  return next
}

/** Sets (or, with undefined or the plain default, removes) the feel at `place` in Global or one App. */
export function withFeel(config: Config, place: string, app: string | null, feel?: EventSetting): Config {
  const clean = trimmed(feel)
  return withBlock(config, block => {
    if (app === null) block.bindings = put(block.bindings, place, clean)
    else block.appBindings = put(block.appBindings, app, put(block.appBindings?.[app], place, clean))
  })
}
/** A combo re-recorded from `from` to `to` keeps its feels, Global's and each App's. */
export function moveFeels(config: Config, from: string, to: string): Config {
  if (from === to) return config
  return withBlock(config, block => {
    const moved = (table: Feels): Feels => { const next = { ...table, [to]: table[from] }; delete next[from]; return next }
    if (block.bindings?.[from]) block.bindings = moved(block.bindings)
    for (const [app, table] of Object.entries(block.appBindings ?? {})) if (table[from]) block.appBindings = { ...block.appBindings, [app]: moved(table) }
  })
}
/** The triggers a place pulls or holds (a key on L2 / R2, a combo with one in it): each has a resting effect. */
export function placeSides(place: string): Side[] {
  const [section, rest = ''] = place.split(/\.(.*)/s)
  const inputs = section === 'triggers' ? (({ prefix, inputs }) => [...prefix, ...inputs])(parseCombo(rest)) : [rest]
  return (['l2', 'r2'] as const).filter(side => inputs.some(input => input === side || input === `${side}Full`))
}

const effectsOf = (config: Config) => (config.triggerEffects ?? {}) as TriggerEffectsBlock
/** The resting effect set for `side` in Global (`app` null) or in that App itself; undefined: none set there. */
export function ownResting(config: Config, side: Side, app: string | null): string | undefined {
  const block = effectsOf(config)
  return (app === null ? block.global : block.apps?.[app])?.[side]
}
/**
 * Global: `value` (off: nothing). An App: `value`, its own 关 included; undefined follows Global again, and an App with
 * neither side left drops out of the list of Apps.
 */
export function withResting(config: Config, side: Side, app: string | null, value?: string): Config {
  const next = structuredClone(config), block = (next.triggerEffects ?? {}) as TriggerEffectsBlock
  if (app === null) {
    const global = put(block.global as Record<string, string> | undefined, side, value === 'off' ? undefined : value) as RestingEffects | undefined
    if (global) block.global = global; else delete block.global
  } else {
    const apps = put(block.apps, app, put(block.apps?.[app] as Record<string, string> | undefined, side, value) as RestingEffects | undefined)
    if (apps) block.apps = apps; else delete block.apps
  }
  next.triggerEffects = block as Record<string, unknown>
  return next
}

// MARK: A feel goes with its function (maintainer 2026-11-30, the same as `dsctl`: Configuration+Feels.swift
// `feelsCleared`; both read `feels.cases.json`).

export type FeelClearedWhy = 'changed' | 'removed' | 'backToGlobal' | 'profileRemoved'
export interface FeelCleared { app: string | null; place: string; why: FeelClearedWhy }

/** JSON with every object's keys in order, so the same content reads the same. */
const stable = (value: unknown): string => JSON.stringify(value, (_key, item: unknown) =>
  item && typeof item === 'object' && !Array.isArray(item)
    ? Object.fromEntries(Object.entries(item as Record<string, unknown>).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)) : item)

/** What the function at `place` is for `app` (its own, else Global's), with a private shortcut's keys. */
function doing(config: Config, place: string, app: string | null): string | undefined {
  const action = (app === null ? undefined : read(config.apps?.[app], place)) ?? read(config, place)
  return named(config, action)
}
function named(config: Config, action: string | undefined): string | undefined {
  if (action === undefined || !action.startsWith('binding:')) return action
  return `${action} ${stable((config.macros as Record<string, unknown> | undefined)?.[action])}`
}

/** What the combo at `place` was for `app` when it went to the trash; undefined: it is not there. */
function trashed(config: Config, place: string, app: string | null): string | undefined {
  if (place.startsWith('base.') && !place.endsWith('Hold')) return undefined
  const entry = config.trash?.[pathKey(place)]
  return entry && named(config, (app === null ? undefined : entry.apps?.[app]) ?? entry.action ?? 'none')
}

/**
 * The feels `next` keeps that went with their function, from `previous` to `next`: a Profile deleted takes its feels;
 * an App's own key back to Global's takes the App's own feel there; a function changed or removed takes its own feel
 * (an App that does what Global does changes with Global). A combo in the trash keeps its feels for when it comes
 * back, until it is deleted there or another function takes its place; a place with nothing bound before keeps its own.
 */
export function feelsCleared(previous: Config, next: Config): FeelCleared[] {
  const block = feelsOf(next)
  if (!Object.keys(block.bindings ?? {}).length && !Object.keys(block.appBindings ?? {}).length) return []
  const tables: [string | null, Feels][] = [[null, block.bindings ?? {}],
    ...Object.entries(block.appBindings ?? {}).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)]
  const out: FeelCleared[] = []
  for (const [app, feels] of tables) {
    const gone = app !== null && app !== selfApp && previous.apps?.[app] !== undefined && next.apps?.[app] === undefined
    for (const place of Object.keys(feels).sort()) {
      if (gone) { out.push({ app, place, why: 'profileRemoved' }); continue }
      const now = doing(next, place, app), bound = now !== undefined && now !== 'none'
      if (!bound && trashed(next, place, app) !== undefined) continue
      if (app !== null && read(previous.apps?.[app], place) !== undefined && read(next.apps?.[app], place) === undefined) {
        out.push({ app, place, why: 'backToGlobal' }); continue
      }
      const live = doing(previous, place, app)
      const old = live === undefined || live === 'none' ? trashed(previous, place, app) : live
      if (old !== undefined && old !== 'none' && now !== old) out.push({ app, place, why: bound ? 'changed' : 'removed' })
    }
  }
  return out
}
export interface RestCleared { app: string | null; side: Side }
/** Whether `app` itself (null: Global or any App but DS Control, whose page keys are shipped) sets a function on this trigger; not the factory's own (`defaults`: L1 + R2 types @). */
function sideUsed(config: Config, side: Side, app: string | null, defaults?: Config): boolean {
  const layers = (app === null ? [config, ...Object.entries(config.apps ?? {}).filter(([id]) => id !== selfApp).map(([, layer]) => layer)] : [config.apps?.[app]]) as (Record<string, Record<string, string> | undefined> | undefined)[]
  return layers.some(layer => ['base', 'macro', 'triggers'].some(section =>
    Object.entries(layer?.[section] ?? {}).some(([slot, action]) => action !== 'none' && placeSides(`${section}.${slot}`).includes(side)
      && !(layer === (config as unknown) && read(defaults, `${section}.${slot}`) === action))))
}
/**
 * The resting effects `next` keeps that went with their functions. A trigger has one effect for every function on it,
 * so it stays while any is left and goes with the last one, a combo moved to the trash included; a Profile deleted
 * takes both sides. A side with no function before keeps its effect: it was chosen for the App (the trigger page).
 */
export function restsCleared(previous: Config, next: Config, defaults?: Config): RestCleared[] {
  const apps = Object.keys(effectsOf(next).apps ?? {}).sort((a, b) => a < b ? -1 : a > b ? 1 : 0)
  return [null, ...apps].flatMap(app => {
    const gone = app !== null && app !== selfApp && previous.apps?.[app] !== undefined && next.apps?.[app] === undefined
    return (['l2', 'r2'] as const).filter(side => ownResting(next, side, app) !== undefined
      && (gone || sideUsed(previous, side, app, defaults) && !sideUsed(next, side, app, defaults))).map(side => ({ app, side }))
  })
}
/**
 * `next` without what belonged to a function, a trigger or a Profile that `previous` had and it has not
 * (`belongings.ts`): the one place anything is let go. The same as `Configuration.following` in Swift.
 */
export function letGo(previous: Config, next: Config, defaults?: Config): Config {
  let out = feelsCleared(previous, next).reduce((config, { app, place }) => withFeel(config, place, app), next)
  out = restsCleared(previous, next, defaults).reduce((config, { app, side }) => withResting(config, side, app), out)
  for (const app of Object.keys(previous.apps ?? {})) if (app !== selfApp && next.apps?.[app] === undefined) out = removeProfile(out, app)
  return pruneBindings(structuredClone(out))
}
