// TASTE-406 · motion and voice-coil pairs (design.md §3.4: every motion has a cue as long as itself).
// One row per event: the motion it goes with, how long that motion is, and the cue played. The cues are voice-coil PCM
// (rendered in `Sources/DSRuntime/WebHaptics.swift`, sent over USB audio or the Bluetooth sender), never the motors.
// Swift checks the lengths (`testMotionCuesLastAsLongAsTheirMotion`); this file is the table the pages and 901 read.
import { useEffect } from 'react'
import scale from '../theme/scale.json'
import { usePadCue } from './PadLayer'
import type { PadCue } from './protocol'

export interface MotionCue {
  /** What happens on screen. */
  event: string
  /** The motion's length in ms (the CSS token it uses); 0: nothing moves, the cue is a short tick. */
  ms: number
  motion: string
  cue: PadCue
}

const { focus, page } = scale.motion
export const motionCues = {
  page: { event: 'page turn (L1 / R1)', ms: page, motion: '--motion-page', cue: 'page' },
  section: { event: 'section turn (L2 / R2)', ms: page, motion: '--motion-page', cue: 'section' },
  focus: { event: 'focus moves', ms: focus, motion: '--motion-focus', cue: 'select' },
  value: { event: 'value steps (← → on a number or slider)', ms: 0, motion: 'none: the number changes at once', cue: 'detent' },
  wheel: { event: 'a time wheel rolls one step (TimeWheel)', ms: focus, motion: '--motion-focus', cue: 'ratchet' },
  drawerIn: { event: 'drawer opens', ms: page, motion: '--motion-page', cue: 'drawer-in' },
  drawerOut: { event: 'drawer closes', ms: Math.round(page * 0.6), motion: '--motion-page × 0.6', cue: 'drawer-out' },
  moment: { event: 'a moment appears', ms: page, motion: '--motion-page', cue: 'moment' },
} as const satisfies Record<string, MotionCue>

/**
 * The hook for a moment (TASTE-208): plays `moment` each time `shown` turns true, as the moment's 300 ms entrance
 * starts. `const Moment = ({ open }) => { useMomentCue(open); … }`.
 */
export function useMomentCue(shown: boolean) {
  const cue = usePadCue()
  useEffect(() => { if (shown) cue(motionCues.moment.cue) }, [shown])   // eslint-disable-line react-hooks/exhaustive-deps -- only when it appears
}
