// XP-117 (design.md §6.2): the page's first request is `hello`; the host answers with the contract it speaks, what it
// can do, which system it runs on and how that keyboard's caps read. The system goes to the key catalog
// (setHostSystem); a host from before the handshake answers with an error, and the page keeps its defaults (macOS).
import { bridgeAssetBase, bridgeCapabilities, bridgeContract, hostKeyLabels, hostLayouts, hostVariants, type BridgeCapability, type BridgeHello, type HostVariant } from '../contracts/bridge.generated'
import { keyRows } from './keyCatalog.generated'
import { setHostSystem } from './hostKeys'

interface Bridge {
  request<T>(type: string, payload?: object): Promise<T>
  subscribeActivity(listener: (active: boolean) => void): () => void
  readonly isActive: boolean
}

const object = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value)
const strings = (value: unknown): value is Record<string, string> => object(value) && Object.values(value).every(item => typeof item === 'string')

/** The answer, field by field; anything malformed is dropped whole. Unknown capabilities are ignored. */
export function parseHello(value: unknown): BridgeHello | null {
  if (!object(value) || !Number.isSafeInteger(value.contract) || !hostVariants.includes(value.variant as never)) return null
  if (!object(value.capabilities) || !object(value.keys) || typeof value.keys.layout !== 'string' || !strings(value.keys.labels)) return null
  if (typeof value.assetBase !== 'string') return null
  const capabilities: Partial<Record<BridgeCapability, boolean>> = {}
  for (const name of bridgeCapabilities) if (typeof value.capabilities[name] === 'boolean') capabilities[name] = value.capabilities[name] as boolean
  return { contract: value.contract as number, capabilities, variant: value.variant as BridgeHello['variant'],
    keys: { layout: value.keys.layout, labels: { ...value.keys.labels } }, assetBase: value.assetBase }
}

let current: BridgeHello | null = null
/** The host's last answer, or null before it (or from a host without the handshake). */
export function hostHello(): BridgeHello | null { return current }
/** What the interface may show conditionally: a capability the host did not report is off. */
export function hostCan(capability: BridgeCapability): boolean { return current?.capabilities[capability] === true }

export function applyHello(hello: BridgeHello): void {
  current = hello
  setHostSystem(hello.variant)
}

/** Asks now if the native side is there, and again whenever it comes back. */
export function connectHostHello(bridge: Bridge): () => void {
  const ask = () => {
    bridge.request<unknown>('hello', { contract: bridgeContract }).then(value => { const hello = parseHello(value); if (hello) applyHello(hello) }).catch(() => {})
  }
  if (bridge.isActive) ask()
  return bridge.subscribeActivity(active => { if (active) ask() })
}

/**
 * What a host on `system` answers (BridgeContract.hello in Swift computes the same): for the preview, which has no
 * host, and for tests. `keys.system` and `keys.fn` come from the key table; `reported` is the rest.
 */
export function helloFor(system: HostVariant, reported: Partial<Record<BridgeCapability, boolean>> = {}): BridgeHello {
  const present = keyRows.filter(row => (system === 'mac' ? row.mac : row.win) !== null)
  const labels: Record<string, string> = {}
  for (const row of present) { const label = row.modifier && hostKeyLabels[system][row.modifier]; if (label) labels[row.name] = label }
  const capabilities: Partial<Record<BridgeCapability, boolean>> = {}
  for (const name of bridgeCapabilities) capabilities[name] = reported[name] ?? false
  capabilities['keys.system'] = present.some(row => row.modifier === 'system')
  capabilities['keys.fn'] = present.some(row => row.modifier === 'fn')
  return { contract: bridgeContract, capabilities, variant: system, keys: { layout: hostLayouts[system], labels }, assetBase: bridgeAssetBase }
}
