// PICK-GUARD: the physical confirmation's page commands (AppBridge+PhysicalConfirm.swift). The page reads and can
// cancel; nothing it sends can confirm. `physicalConfirmTrial` starts a request nobody redeems (the Lab's 试一次).

export const confirmChecks = ['source', 'continuity', 'analog', 'tremor', 'singleUse'] as const
export type ConfirmCheck = typeof confirmChecks[number]
export type ConfirmCancel = 'user' | 'timeout' | 'controllerLost'
export type ConfirmUnavailable = 'noController' | 'remoteOnly' | 'forwarding' | 'busy'
export type ConfirmOutcome = 'confirmed' | 'cancelled' | 'untrusted' | 'unavailable'
export type ConfirmSubject = 'left' | 'right' | 'l2' | 'r2' | 'triggers'

export interface ConfirmPoint { x: number; y: number }
export interface PhysicalConfirmState {
  /** A request is waiting for the gesture. */
  active: boolean
  /** The dictionary key of what is being confirmed. */
  prompt?: string
  /** Each stick's target, degrees clockwise from straight up. */
  targets?: { left: number; right: number }
  /** −1…1, y up positive. */
  sticks: { left: ConfirmPoint; right: ConfirmPoint }
  triggers: { l2: number; r2: number }
  inRange: { left: boolean; right: boolean; l2: boolean; r2: boolean }
  /** 0…1 of the hold. */
  progress: number
  /** Seconds before it gives up. */
  remaining: number
  /** The request's whole time limit in seconds (what `remaining` counts down from). */
  timeout?: number
  /** What the gesture asks: pushed this far, within this many degrees; triggers inside the band. */
  gesture: { magnitude: number; tolerance: number; band: [number, number] }
  /** Why a request cannot start now. */
  unavailable?: ConfirmUnavailable
  last?: {
    outcome: ConfirmOutcome
    prompt: string
    at: number
    /** The cancel, the failed check, or why it was unavailable. */
    reason?: ConfirmCancel | ConfirmCheck | ConfirmUnavailable
    /** For `untrusted`: what in the check failed, and which value. */
    detail?: string
    subject?: ConfirmSubject
  }
}

export interface PhysicalConfirmCommands {
  physicalConfirmState: { payload: Record<string, never>; result: PhysicalConfirmState }
  physicalConfirmCancel: { payload: Record<string, never>; result: Record<string, never> }
  physicalConfirmTrial: { payload: Record<string, never>; result: { started: boolean } }
}
