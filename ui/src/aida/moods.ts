// How AIDA's body moves. Each mood has a pose it keeps up for as long as it lasts, and some
// begin with one gesture that starts and ends at nothing, so moods can follow each other at any moment without a jump. The
// moods' names, their light and what the hand feels are native (AidaLight.swift, HapticCues.swift).
import type { GapLight } from '../core/lightGap'

export type Mood = '' | 'listening' | 'thinking' | 'writing' | 'acting' | 'done' | 'failed'
/** Radians; `y` in pixels, down. */
export type Pose = { pitch: number; roll: number; yaw: number; y: number }
const { sin, PI, abs, max, min } = Math

/** Kept up while the mood lasts; `t` runs on through all of them. */
const held: Record<Mood, (t: number) => Pose> = {
  // Afloat: three slow turns out of step with each other.
  '': t => ({ pitch: 0.46 + 0.07 * sin(t * 1.3), roll: 0.1 + 0.05 * sin(t * 1.1), yaw: -0.22 + 0.1 * sin(t * 0.9), y: 4 * sin(t * 1.6) }),
  // An ear to the user: head on one side, turned towards the box, holding nearly still. The voice nods it (Companion.tsx).
  listening: t => ({ pitch: 0.34 + 0.015 * sin(t * 1.3), roll: 0.52 + 0.025 * sin(t * 1.1), yaw: -0.62 + 0.03 * sin(t * 0.9), y: -5 + 1.2 * sin(t * 1.6) }),
  // Head up, looking slowly from side to side.
  thinking: t => ({ pitch: 0.26 + 0.05 * sin(t * 1.1), roll: 0.08 + 0.13 * sin(t * 0.75), yaw: 0.55 * sin(t * 1.5), y: 4 * sin(t * 1.6) }),
  // Bent over the page, small quick bounces, left hand and right hand.
  writing: t => ({ pitch: 0.7 + 0.05 * sin(t * 9), roll: 0.09 * sin(t * 4.5), yaw: -0.1 + 0.16 * sin(t * 1.2), y: 1 - 4 * abs(sin(t * 4.5)) }),
  // A dive: nose down, banking.
  acting: t => ({ pitch: 0.82 + 0.08 * sin(t * 2.2), roll: 0.34 * sin(t * 1.7), yaw: -0.25 + 0.2 * sin(t * 1.7 - 0.8), y: 5 * sin(t * 2.2) }),
  // Pleased: afloat, a little quicker and facing the user.
  done: t => ({ pitch: 0.4 + 0.06 * sin(t * 1.7), roll: 0.08 + 0.08 * sin(t * 1.7), yaw: -0.12 + 0.1 * sin(t * 1.1), y: 4 * sin(t * 2) }),
  // Sunk, head hanging, hardly moving.
  failed: t => ({ pitch: 0.76 + 0.02 * sin(t * 0.8), roll: -0.24 + 0.02 * sin(t * 0.7), yaw: -0.1 + 0.04 * sin(t * 0.6), y: 9 + 1.5 * sin(t * 1.1) }),
}
const part = (s: number, from: number, length: number) => max(0, min(1, (s - from) / length))
/** The gesture a mood begins with, `s` seconds in; `heard`: whatever follows the user's voice. */
const first: Partial<Record<Mood | 'heard', (s: number) => Partial<Pose>>> = {
  // Pricks up: a start, then the ear.
  listening: s => ({ y: -9 * sin(PI * part(s, 0, 0.2)), pitch: -0.2 * sin(PI * part(s, 0, 0.2)) }),
  // A small nod: got it.
  heard: s => ({ pitch: 0.26 * sin(PI * part(s, 0.05, 0.3)) }),
  // A nod: on it.
  thinking: s => ({ pitch: 0.34 * sin(PI * part(s, 0, 0.32)), y: 5 * sin(PI * part(s, 0, 0.32)) }),
  // Two hops on the two taps in the hand, then a shrug of the shoulders.
  done: s => ({ y: -13 * sin(PI * part(s, 0, 0.17)) - 9 * sin(PI * part(s, 0.17, 0.17)), roll: 0.22 * sin(2 * PI * part(s, 0.34, 0.5)) }),
  // Shakes its head, less each time.
  failed: s => ({ yaw: 0.75 * sin(4 * PI * part(s, 0, 0.75)) * (1 - 0.6 * part(s, 0, 0.75)) }),
}
/** Showing a key on its own body (the first-run guide): the face of it to the user, tipped enough to see the shoulders. */
export const teach = (t: number): Pose => ({ pitch: 0.72, roll: 0, yaw: 0.05 * sin(t * 0.9), y: 3 * sin(t * 1.6) })
/** Added while it talks: a small nod to every syllable. */
export const speak = (t: number) => ({ pitch: 0.05 * sin(t * 11), y: -3 * abs(sin(t * 11)) })
export const hold = (mood: Mood, t: number): Pose => held[mood](t)
export const gesture = (mood: Mood | 'heard', s: number): Pose => ({ pitch: 0, roll: 0, yaw: 0, y: 0, ...first[mood]?.(s) })

/** The way out, `s` seconds in, from the pose it is in: a crouch, two and a half somersaults tight and quick, then opened out
 *  head down, straight and still. The leap and the fall off the screen are the window's own (AidaShape.swift `AidaExit`, which
 *  leaves the ground at the same `jump`), so the controller only turns here. */
export function leave(s: number, from: Pose): Pose {
  const crouch = sin(PI * part(s, 0, jump)), over = part(s, jump, tumble), k = over * (1.5 - 0.5 * over * over), stay = 1 - k
  return { pitch: from.pitch * stay + 0.4 * crouch + 5 * PI * k, roll: from.roll * stay, yaw: from.yaw * stay, y: from.y * stay + 8 * crouch }
}
export const jump = 0.2, tumble = 0.72, leaveFor = jump + tumble

const rgb = (color: string) => [1, 3, 5].map(at => parseInt(color.slice(at, at + 2), 16))
const hex = (color: number[]) => '#' + color.map(value => Math.round(value).toString(16).padStart(2, '0')).join('')
const mix = (from: number[], to: number[], k: number) => hex(from.map((value, i) => value * (1 - k) + to[i] * k))
/** The model's lit gap beside the touchpad for the real bar's colour now, and its glow. A lamp
 *  turned down is dark plastic with a little colour, not black. */
export function lit(light: string): GapLight {
  const now = rgb(light), level = max(...now) / 255, hue = now.map(value => level ? value / level : 0)
  return { bar: mix([16, 32, 74], hue, level ? 0.45 + 0.55 * level : 0), hue: hex(hue), strength: level }
}
