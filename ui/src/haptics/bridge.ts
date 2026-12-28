// CFG-HAPTIC: typed `haptic…` commands (contracts/haptics.ts).
import type { BridgeClient } from '../bridge'
import type { HapticCommands, HapticEvent } from '../contracts/haptics'

export function haptic<K extends keyof HapticCommands>(client: BridgeClient, type: K, payload: HapticCommands[K]['payload']): Promise<HapticCommands[K]['result']> {
  return client.request<HapticCommands[K]['result']>(type, payload)
}
/** The editor's own cue for an action; never fails the action. */
export function hapticEvent(client: BridgeClient, event: HapticEvent): void {
  if (client.isActive) void haptic(client, 'hapticEvent', { name: `haptic-${event}` }).catch(() => undefined)
}
