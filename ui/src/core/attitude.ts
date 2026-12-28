/** How the controller is being held, as offsets from a relaxed two-handed grip. Radians. */
export interface Attitude {
  pitch: number; roll: number; yaw: number
  /** Filtered gravity direction the tilt was read from; carried between samples by the filter. */
  gravity?: readonly [number, number, number]
}
export const restingAttitude: Attitude = { pitch: 0, roll: 0, yaw: 0 }

// A controller held in the lap points its face up and towards the player by roughly this much.
const GRIP_PITCH = 0.6
// Low-pass corner while the controller is held still, and how fast it opens up as the gyro reports
// real movement (Hz per rad/s). Still hands get heavy smoothing; a deliberate tilt stays immediate.
const STILL_CUTOFF = 0.7, CUTOFF_PER_SPEED = 2.2, MAX_CUTOFF = 10
// Gyro readings below this are hand tremor and sensor noise, not a turn.
const TURN_DEADBAND = 0.06
const limit = (value: number, bound: number) => Math.max(-bound, Math.min(bound, value))

/**
 * Tilt comes from gravity, which never drifts. Turning left/right has no gravity reference, so it
 * is integrated from the gyro and eased back to centre; it shows the gesture, not a compass heading.
 *
 * The accelerometer also feels every button press, tremor and rumble, so its reading is low-passed
 * before the angles are taken. The filter is speed-adaptive (the idea behind the One Euro filter):
 * the gyro's magnitude — which needs no axis convention — says whether the hand is really moving.
 *
 * Frame (GameController): x to the player's right, y out of the top edge, z out of the face.
 */
export function fuseAttitude(previous: Attitude, motion: { gravity: readonly number[]; rotation: readonly number[] }, seconds: number): Attitude {
  const [mx, my, mz] = motion.gravity, length = Math.hypot(mx, my, mz)
  if (!Number.isFinite(length) || length < 0.2) return previous
  const dt = Number.isFinite(seconds) && seconds > 0 && seconds < 0.5 ? seconds : 0
  const [wx, wy, wz] = motion.rotation, measuredSpeed = Math.hypot(wx, wy, wz), speed = Number.isFinite(measuredSpeed) ? measuredSpeed : 0
  let gravity: [number, number, number] = [mx / length, my / length, mz / length]
  if (previous.gravity && dt > 0) {
    // A reading far from 1 g is the hand accelerating the controller, not gravity: trust it less.
    const trust = Math.max(0.1, 1 - Math.abs(length - 1) * 3)
    const cutoff = Math.min(MAX_CUTOFF, STILL_CUTOFF + CUTOFF_PER_SPEED * speed)
    const gain = (1 - Math.exp(-2 * Math.PI * cutoff * dt)) * trust
    const [px, py, pz] = previous.gravity
    gravity = [px + (gravity[0] - px) * gain, py + (gravity[1] - py) * gain, pz + (gravity[2] - pz) * gain]
  }
  const [gx, gy, gz] = gravity
  const pitch = Math.atan2(-gy, -gz) - GRIP_PITCH, roll = Math.atan2(gx, Math.hypot(gy, gz))
  // Turning the whole controller left or right is rotation about the vertical, i.e. about gravity.
  const around = -(wx * gx + wy * gy + wz * gz) / Math.hypot(gx, gy, gz)
  const spin = Number.isFinite(around) && Math.abs(around) > TURN_DEADBAND ? around : 0
  const yaw = limit((previous.yaw + spin * dt) * Math.exp(-dt / 2.5), 1.2)
  return { pitch: limit(pitch, 1.4), roll: limit(roll, 1.4), yaw, gravity }
}
