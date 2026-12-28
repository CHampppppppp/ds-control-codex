// FILTER: the chain the interface is wearing right now, in memory, with a subscription (like theme/current.ts). It
// starts empty; the stored chain (config.json `filter`, step 6) is put on whenever native's status says it changed.
import { normalizeChain, type Chain } from './model'

type Listener = (chain: Chain) => void

let current: Chain = []
const listeners = new Set<Listener>()

export const currentChain = (): Chain => current

/** Switches the chain: normalised, then every subscriber hears it once. The same chain again is a no-op. */
export function setCurrentChain(chain: Chain): void {
  const next = normalizeChain(chain)
  if (JSON.stringify(next) === JSON.stringify(current)) return
  current = next
  for (const listener of [...listeners]) listener(current)
}

export function subscribeChain(listener: Listener): () => void {
  listeners.add(listener)
  return () => { listeners.delete(listener) }
}

/** Where a stage reads its chain from. Only stages that hand one in are filtered (the lab scenes are not: brief §5). */
export interface FilterSource {
  get(): Chain
  subscribe(listener: Listener): () => void
}

export const currentFilterSource: FilterSource = { get: currentChain, subscribe: subscribeChain }
