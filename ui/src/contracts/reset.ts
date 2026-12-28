// AC-SAFE: 恢复默认 (chosen blocks), 恢复出厂设置 and the configuration's status (AppBridge+Reset.swift).
import type { ConfigEnvelope, Revision } from './config'

/** `ResetBlock` (Sources/DSConfig/Reset.swift), in its order. The last three are ticked only when the user asks. */
export const resetBlocks = ['keys', 'input', 'ownership', 'handoff', 'haptics', 'light', 'triggers', 'microphone', 'appearance', 'reminders', 'wheelSettings', 'profiles', 'macros', 'wheelContent'] as const
export type ResetBlock = typeof resetBlocks[number]
export const resetBlocksOffByDefault: readonly ResetBlock[] = ['profiles', 'macros', 'wheelContent']

/** A problem as `ConfigProblem.json`. */
export interface ConfigProblemJSON { code: string; rule?: string; ref?: string; path?: string; reason: string; next: string; available?: string[] }
export interface ExternalChange { at: string; accepted: boolean; version: string | null; problems: ConfigProblemJSON[] }
export interface ConfigStatus { warnings: ConfigProblemJSON[]; lastExternalChange: ExternalChange | null; historyError: string | null }

export type FactoryResetOutcome = 'done' | 'cancelled' | 'untrusted' | 'unavailable' | 'failed'
export interface FactoryResetState {
  running: boolean
  last: { outcome: FactoryResetOutcome; reason?: string; detail?: string; subject?: string; at: string; backup?: string; message?: string } | null
  /** Why the confirmation cannot start now (`ConfirmUnavailable`), or null. */
  unavailable: 'noController' | 'remoteOnly' | 'forwarding' | 'busy' | null
}

export interface ResetCommands {
  resetBlocks: { payload: { expectedRevision: Revision; blocks: ResetBlock[] }; result: ConfigEnvelope }
  factoryReset: { payload: Record<string, never>; result: { started: boolean } }
  factoryResetState: { payload: Record<string, never>; result: FactoryResetState }
  configStatus: { payload: Record<string, never>; result: ConfigStatus }
}
