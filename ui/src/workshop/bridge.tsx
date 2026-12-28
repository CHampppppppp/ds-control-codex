// CFG-REMIND · Workshop: the bridge for pages that talk to the App beyond the configuration model (Workshop's tools,
// the reminder list's 试听 and timers). App.tsx provides it; outside it (a component tested alone) it is the native one.
import { createContext, useContext, type ReactNode } from 'react'
import { nativeBridge, type BridgeClient } from '../bridge'
import type { WorkshopCommands } from '../contracts/workshop'

const BridgeContext = createContext<BridgeClient | null>(null)

export function BridgeProvider({ client, children }: { client?: BridgeClient; children: ReactNode }) {
  return <BridgeContext.Provider value={client ?? nativeBridge}>{children}</BridgeContext.Provider>
}
export function useBridge(): BridgeClient { return useContext(BridgeContext) ?? nativeBridge }

/** A typed Workshop command. */
export function workshop<K extends keyof WorkshopCommands>(client: BridgeClient, type: K, payload: WorkshopCommands[K]['payload']): Promise<WorkshopCommands[K]['result']> {
  return client.request<WorkshopCommands[K]['result']>(type, payload)
}
