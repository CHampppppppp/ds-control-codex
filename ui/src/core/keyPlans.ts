// XP-104, 2026-12-22: a key plan as the page edits it, and as the App stores it. The App stores a Mac's keys as macOS
// key codes (`keyCodes`, what every file before Windows holds) and anything else by name (`keys`), a list per system
// when it says whose keys they are (`{"win": ["SystemLeft", "KeyE"]}`). The page edits one list of codes: the list of
// the system it runs on when there is one, else the one the plan was written with. A key a Mac lacks (the Windows
// key) has a code of the page's own (`codeForName`). What comes back unedited is written as it came; an edited plan
// keeps the other system's keys and gets this system's own list.
import { keyRows } from './keyCatalog.generated'
import { hostSystem, type HostSystem } from './hostKeys'
import type { Config, KeyPlan, Macro } from '../contracts/config'

/** Codes from here up name keys without a macOS code, by their row in the key table. */
export const ownCodeBase = 1000
export const codeForName = (name: string): number | undefined => {
  const index = keyRows.findIndex(row => row.name === name)
  return index < 0 ? undefined : keyRows[index].mac ?? ownCodeBase + index
}
export const nameForCode = (code: number): string | undefined =>
  code >= ownCodeBase ? keyRows[code - ownCodeBase]?.name : keyRows.find(row => row.mac === code)?.name
export const rowForCode = (code: number) => code >= ownCodeBase ? keyRows[code - ownCodeBase] : keyRows.find(row => row.mac === code)

type Stored = { keyCodes?: number[]; keys?: string[] | Partial<Record<HostSystem, string[]>>; mode?: 'tap' | 'hold' }
const codes = (names: readonly string[]): number[] => names.map(codeForName).filter((code): code is number => code !== undefined)
const same = (a: readonly number[], b: readonly number[] | undefined) => !!b && a.length === b.length && a.every((code, index) => code === b[index])

/** A stored plan as the page edits it on `system`. */
export function planIn(stored: Stored, system: HostSystem = hostSystem()): KeyPlan {
  if ('asRead' in stored) return stored as KeyPlan
  const mode = stored.mode
  let list: number[]
  if (Array.isArray(stored.keyCodes)) list = [...stored.keyCodes]
  else if (Array.isArray(stored.keys)) list = codes(stored.keys)
  else if (stored.keys && typeof stored.keys === 'object') {
    const lists = stored.keys
    list = codes(lists[system] ?? lists.mac ?? lists.win ?? [])
  } else list = []
  const asRead: KeyPlan['asRead'] = { stored: structuredClone(stored), codes: [...list] }
  return { keyCodes: list, ...(mode ? { mode } : {}), asRead }
}

/** A plan as the App stores it; edited on `system`, it keeps what the other system had. */
export function planOut(plan: KeyPlan, system: HostSystem = hostSystem()): Stored {
  const { asRead, ...rest } = plan
  const mode = rest.mode ? { mode: rest.mode } : {}
  if (asRead && same(plan.keyCodes, asRead.codes)) return { ...withoutMode(asRead.stored), ...mode }
  const names = plan.keyCodes.map(nameForCode).filter((name): name is string => name !== undefined)
  const before = asRead?.stored
  const lists: Partial<Record<HostSystem, string[]>> =
    before?.keys && !Array.isArray(before.keys) ? { ...before.keys }
      : before?.keyCodes || Array.isArray(before?.keys) ? { mac: (before.keys as string[] | undefined) ?? (before.keyCodes ?? []).map(code => nameForCode(code) ?? '') }
        : {}
  if (system === 'mac' && Object.keys(lists).every(key => key === 'mac')) {
    return plan.keyCodes.every(code => code < ownCodeBase) ? { keyCodes: [...plan.keyCodes], ...mode } : { keys: names, ...mode }
  }
  lists[system] = names
  return { keys: lists, ...mode }
}
const withoutMode = ({ mode: _mode, ...rest }: Stored): Stored => rest

const mapMacro = (macro: Macro, change: (plan: KeyPlan) => KeyPlan | Stored): Macro => {
  if ('steps' in macro) return { steps: macro.steps.map(step => 'key' in step ? { key: change(step.key) as KeyPlan } : step) }
  return change(macro as KeyPlan) as KeyPlan
}
const mapPlans = (config: Config, change: (plan: KeyPlan) => KeyPlan | Stored): Config => {
  if (!config?.macros) return config
  return { ...config, macros: Object.fromEntries(Object.entries(config.macros).map(([id, macro]) => [id, mapMacro(macro, change)])) }
}
/** Every plan of a configuration the App sent, as the page edits it. */
export const plansIn = (config: Config, system: HostSystem = hostSystem()): Config => mapPlans(config, plan => planIn(plan as Stored, system))
/** Every plan as the App stores it. */
export const plansOut = (config: Config, system: HostSystem = hostSystem()): Config => mapPlans(config, plan => planOut(plan, system))
