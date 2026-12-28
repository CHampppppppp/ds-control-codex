/** TSK-WHEEL / CFG-WHEEL: the places of a skill wheel. Every place a wheel may have (`slots` 8). */
export const allWheelSlots = ['up', 'upRight', 'right', 'downRight', 'down', 'downLeft', 'left', 'upLeft'] as const
export type WheelSlot = typeof allWheelSlots[number]
/** How many places a wheel may have. */
export const slotCounts = [4, 6, 8] as const
export type SlotCount = typeof slotCounts[number]

/** The six places as shipped, laid out like a honeycomb around the centre (one straight up, one straight down). */
export const wheelSlots = ['up', 'upRight', 'downRight', 'down', 'downLeft', 'upLeft'] as const satisfies readonly WheelSlot[]

/** The places of a wheel of `count` (same order as the app's `SkillWheel.Slot.layout`). */
export function slotLayout(count: number): readonly WheelSlot[] {
  return count === 4 ? ['up', 'right', 'down', 'left'] : count === 8 ? allWheelSlots : wheelSlots
}

/** Degrees, counterclockwise from the right, with up positive (as the stick reports it), in a wheel of `count`. */
export function slotAngleIn(slot: WheelSlot, count: number): number {
  const honeycomb = count === 6
  switch (slot) {
    case 'up': return 90
    case 'down': return -90
    case 'right': return 0
    case 'left': return 180
    case 'upRight': return honeycomb ? 30 : 45
    case 'downRight': return honeycomb ? -30 : -45
    case 'downLeft': return honeycomb ? -150 : -135
    case 'upLeft': return honeycomb ? 150 : 135
  }
}
/** The shipped (six-place) angles. */
export const slotAngle = Object.fromEntries(allWheelSlots.map(slot => [slot, slotAngleIn(slot, 6)])) as Record<WheelSlot, number>

/** Where a slot sits in screen coordinates (y grows downwards), `radius` from the centre. */
export function slotPosition(slot: WheelSlot, radius: number, count = 6): { x: number; y: number } {
  const a = slotAngleIn(slot, count) * Math.PI / 180
  return { x: Math.cos(a) * radius, y: -Math.sin(a) * radius }
}

/** Past this the stick picks a slot; under `release` it picks none; in between it keeps what it had. */
export const pickThreshold = 0.5, releaseThreshold = 0.3

/** The slot the stick points at (`y` up), among the filled ones; same rule as the app's `SkillWheel`. */
export function pickSlot(stick: { x: number; y: number }, previous: WheelSlot | null, filled: ReadonlySet<WheelSlot>,
  count = 6, thresholds: { pickAt: number; noneUnder: number } = { pickAt: pickThreshold, noneUnder: releaseThreshold }): WheelSlot | null {
  const length = Math.hypot(stick.x, stick.y)
  if (length < thresholds.noneUnder) return null
  if (length < thresholds.pickAt) return previous
  const angle = Math.atan2(stick.y, stick.x) * 180 / Math.PI
  const places = slotLayout(count)
  const nearest = places.reduce((best, slot) => distance(angle, slotAngleIn(slot, count)) < distance(angle, slotAngleIn(best, count)) ? slot : best)
  return filled.has(nearest) ? nearest : null
}
const distance = (a: number, b: number) => { const d = Math.abs(a - b) % 360; return d > 180 ? 360 - d : d }

/** The voice-coil pan of a place (-1 left … +1 right), as the app plays `wheel-pick`. */
export const slotPan = (slot: WheelSlot, count = 6) => Math.round(Math.cos(slotAngleIn(slot, count) * Math.PI / 180) * 100) / 100
