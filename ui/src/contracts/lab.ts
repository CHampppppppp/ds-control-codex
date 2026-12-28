import { t } from '../i18n'
// LAB-AIRDRAW: the Lab page's bridge commands (AppBridge+Lab.swift, Lab.swift).

/** R2's feel while drawing (slope effects: resistance grows with the pull). */
export const labEffects = ['bow', 'soft', 'firm', 'off'] as const
export type LabEffect = typeof labEffects[number]
export const labEffectNames: Record<LabEffect, string> = { bow: t('lab.trigger.bow.name'), soft: t('lab.trigger.soft.name'), firm: t('lab.trigger.hard.name'), off: t('lab.trigger.off.name') }

/** Every Lab action's voice-coil cue (LabNames.swift), sent with `labEvent`. */
export const labEvents = ['stroke-start', 'stroke-end', 'ink', 'calibrated', 'recentre', 'undo', 'clear', 'mode', 'view',
  // LAB-DICE: a die on a wall, a die on a die, the box come to rest, a throw from the button.
  'dice-hit', 'dice-clack', 'dice-settle', 'dice-throw',
  // One grain of rolling; at rest on every highest face (or every coin alike); at rest on all ones.
  'dice-roll', 'dice-crit', 'dice-fumble'] as const
export type LabEvent = typeof labEvents[number]

/**
 * One report: [t, gx, gy, gz, ax, ay, az, r2, lx, ly, rx, ry]. `t` is sensor seconds since the capture began; gyro
 * rad/s and accelerometer g with x to the right, y out of the top edge, z out of the face; R2 0–1; sticks −1…1, up +.
 * While capturing, the sticks are the page's: the App sends no stick steps or scroll.
 * LAB-DICE: then the first finger on the touchpad — x right and y away from the player, each −1…1 across the pad, and 1
 * while it is down, followed by L2 travel (0–1). With `labCapture`'s `touch`, the touchpad is the page's too: it moves no pointer.
 */
export type LabRow = [
  time: number, gx: number, gy: number, gz: number, ax: number, ay: number, az: number,
  r2: number, lx: number, ly: number, rx: number, ry: number,
]

/** The base motion row, optionally extended with touch X/Y/down and L2 in that order. */
export type LabSampleRow = [...LabRow, ...number[]]

export interface LabCommands {
  labCapture: { payload: { on: boolean; effect?: LabEffect; touch?: boolean }; result: { capturing: boolean } }
  labRead: { payload: Record<string, never>; result: { capturing: boolean; samples: LabSampleRow[]; dropped: number; transport: string | null } }
  /**
   * `gain` (0–1.5, default 1) scales the cue: a hit sounds as hard as it was. For the two dice hits: `material` (a name
   * in the haptics library) is what the hit is made of, and `pitch` (0.5–2) scales it.
   */
  labEvent: { payload: { name: `lab-${LabEvent}`; pan?: number; gain?: number; material?: string; pitch?: number }; result: { played: boolean } }
}
