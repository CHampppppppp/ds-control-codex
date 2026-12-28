// FILTER: the chain stored in config.json (`filter`, Sources/DSConfig/Configuration+Filter.swift). Native sends the
// chain to draw with every status (`Snapshot.filter`); the page draws it at once, and a switch after the first plays a
// voice-coil cue. A switch from the page, `dsctl filter …` or 撤销 all arrive the same way.
//
// The reading rules are Swift's, the same on both sides (`stored.test.ts` holds them together with `cases.json`).
import { CHAIN_MAX, filterParams, isFilterId, normalizeChain, type Chain, type FilterStep } from './model'
import { setCurrentChain } from './current'

/** One step as config.json writes it: flat, `{ "id": "comic", "ink": 2 }`. */
export type StoredStep = { id: string } & Record<string, unknown>
/** A chain the player saved under a name. */
export interface SavedChain { name: string; chain: StoredStep[] }
/** config.json's optional `filter` block. Absent: the empty chain, no saved chains. */
export interface FilterBlock { current?: StoredStep[]; mine?: Record<string, SavedChain> }

export const MINE_MAX = 32
export const NAME_LENGTH = 24
export const validChainId = (id: string): boolean => /^[a-z][a-z0-9-]{0,23}$/.test(id)
export const validChainName = (name: unknown): name is string =>
  typeof name === 'string' && name.trim() !== '' && name === name.trim() && [...name].length <= NAME_LENGTH && !/\p{Cc}/u.test(name)

const isObject = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value)

/** One step, or null where Swift would refuse it: an unknown filter, an unknown number, a number out of range. */
export function readStep(value: unknown): FilterStep | null {
  if (!isObject(value) || !isFilterId(value.id)) return null
  const specs = filterParams[value.id]
  const params: Record<string, number> = {}
  for (const [name, given] of Object.entries(value)) {
    if (name === 'id') continue
    const spec = Object.hasOwn(specs, name) ? specs[name] : undefined
    if (!spec || typeof given !== 'number' || !Number.isFinite(given) || given < spec.min || given > spec.max) return null
    params[name] = given
  }
  return { id: value.id, params }
}

/** A whole chain, or null where Swift would refuse it (not a list, longer than `CHAIN_MAX`, any step refused). */
export function readChain(value: unknown): Chain | null {
  if (!Array.isArray(value) || value.length > CHAIN_MAX) return null
  const steps = value.map(readStep)
  return steps.every((step): step is FilterStep => step !== null) ? steps : null
}

/** A whole block, or null where Swift would refuse it. */
export function readBlock(value: unknown): { current: Chain; mine: Record<string, { name: string; chain: Chain }> } | null {
  if (!isObject(value) || Object.keys(value).some(key => key !== 'current' && key !== 'mine')) return null
  const current = value.current === undefined ? [] : readChain(value.current)
  if (!current) return null
  const mine: Record<string, { name: string; chain: Chain }> = {}
  if (value.mine !== undefined) {
    if (!isObject(value.mine) || Object.keys(value.mine).length > MINE_MAX) return null
    for (const [id, entry] of Object.entries(value.mine)) {
      if (!validChainId(id) || !isObject(entry) || Object.keys(entry).some(key => key !== 'name' && key !== 'chain')) return null
      if (!validChainName(entry.name)) return null
      const chain = readChain(entry.chain)
      if (!chain) return null
      mine[id] = { name: entry.name, chain }
    }
  }
  return { current, mine }
}

/** A step as config.json writes it. */
export const storedStep = (step: FilterStep): StoredStep => ({ id: step.id, ...step.params })

/**
 * Draws each stored chain it is handed. The first only sets what the page starts with; every later change plays `cue`
 * (the voice coils: every feedback has a cue). The same chain again does nothing; a chain the rules refuse is ignored.
 */
export function followStoredChain(cue: () => void): (stored: unknown) => boolean {
  let drawn: string | null = null
  return stored => {
    if (stored === undefined || stored === null) return false
    const read = readChain(stored)
    if (!read) return false
    const chain = normalizeChain(read)
    const key = JSON.stringify(chain)
    if (key === drawn) return false
    const first = drawn === null
    drawn = key
    setCurrentChain(chain)
    if (!first) cue()
    return !first
  }
}
