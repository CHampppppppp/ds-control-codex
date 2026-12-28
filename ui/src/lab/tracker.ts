// LAB-AIRDRAW: where the controller is in space, from its six-axis sensor alone (three.js math throughout).
//
// 1. Held still for 0.6 s: the gyro's bias and the accelerometer's reading of gravity are taken.
// 2. Integrate gyro orientation at the report rate; use gravity to correct tilt during detected rest.
// 3. Subtract gravity in the calibrated frame, then low-pass the linear acceleration.
// 4. Integrate acceleration and velocity. Reset velocity and filter history only between strokes at detected rest.
//
// Sensor frame (Lab.swift): x right, y out of the top edge, z out of the face; lying flat it reads +1 g on z. Room: the controller at
// calibration, levelled. Scene: three.js (x right, y up, z towards the viewer).
import { Matrix4, Quaternion, Vector3 } from 'three'
import type { LabSampleRow } from '../contracts/lab'

export type TrackingMode = 'inertial' | 'pointer' | 'hybrid'
export interface TrackerSettings {
  mode: TrackingMode
  /** Low-pass corner on linear acceleration, Hz. */
  lowPassHz: number
  /** Scene units per metre moved. */
  scale: number
}
export const defaultSettings: TrackerSettings = { mode: 'pointer', lowPassHz: 18, scale: 4 }

export const POINTER_REACH = 1.6
const G = 9.80665
const CALIBRATE = 0.6, STILL_GYRO = 0.07, STILL_ACCEL = 0.035, STILL_FOR = 0.06, MAX_DT = 0.02
const TOP = new Vector3(0, 1, 0)

export interface TrackerStep { position: Vector3; r2: number; calibrated?: boolean }

export class Tracker {
  settings: TrackerSettings
  calibrating = true
  rate = 0
  private window = { seconds: 0, n: 0, gyro: new Vector3(), accel: new Vector3() }
  private bias = new Vector3()
  private gravity = new Vector3(0, 0, 1)
  private q = new Quaternion()
  private room = new Matrix4()                // room → scene
  private linear = new Vector3()
  private velocity = new Vector3()
  private offset = new Vector3()
  private stillFor = 0
  private last?: number

  constructor(settings: TrackerSettings = defaultSettings) { this.settings = { ...settings } }

  get still() { return this.stillFor >= STILL_FOR }
  get progress() { return Math.min(1, this.window.seconds / CALIBRATE) }
  get speed() { return this.velocity.length() }

  recalibrate() { this.calibrating = true; this.window = { seconds: 0, n: 0, gyro: new Vector3(), accel: new Vector3() }; this.q.identity(); this.recentre() }
  /** The pen back to the origin, facing where the controller points now. */
  recentre() { this.velocity.set(0, 0, 0); this.offset.set(0, 0, 0); this.linear.set(0, 0, 0); if (!this.calibrating) this.level() }
  restart() { this.last = undefined; this.recalibrate() }

  step(row: LabSampleRow): TrackerStep | null {
    const [t, gx, gy, gz, ax, ay, az, r2] = row
    if (!row.every(Number.isFinite)) return null
    const dt = this.last === undefined || t <= this.last ? 0 : Math.min(MAX_DT, t - this.last)
    if (this.last !== undefined && t > this.last) this.rate += (1 / (t - this.last) - this.rate) * (this.rate ? 0.02 : 1)
    this.last = t
    const gyro = new Vector3(gx, gy, gz), accel = new Vector3(ax, ay, az)
    if (this.calibrating) return this.calibrate(gyro, accel, dt, r2)
    if (dt > 0) this.integrate(gyro, accel, dt, r2 > 0.03)
    return { position: this.position(), r2 }
  }

  private integrate(gyro: Vector3, accel: Vector3, dt: number, drawing: boolean) {
    const w = gyro.clone().sub(this.bias)
    // Still: barely turning, and the reading (turned into the room) is gravity alone — the whole vector, since a sideways
    // push hardly changes the reading's length.
    const off = accel.clone().applyQuaternion(this.q).sub(this.gravity).length()
    this.stillFor = w.length() < STILL_GYRO && off < STILL_ACCEL ? this.stillFor + dt : 0
    // Tilt correction: the reading's direction against where gravity should be in the body now.
    const expected = this.gravity.clone().normalize().applyQuaternion(this.q.clone().invert())
    // Low acceleration cannot distinguish rest from constant velocity. During a stroke,
    // preserve velocity and keep translation out of the gravity/bias correction.
    const resting = this.still && !drawing
    const kp = resting ? 2 : 0
    if (kp) w.addScaledVector(accel.clone().normalize().cross(expected), kp)
    const angle = w.length() * dt
    if (angle > 0) this.q.multiply(new Quaternion().setFromAxisAngle(w.clone().normalize(), angle)).normalize()
    if (resting) this.bias.lerp(gyro, Math.min(1, dt / 4))

    if (resting) {
      this.velocity.set(0, 0, 0)
      this.linear.set(0, 0, 0)
      return
    }

    const raw = accel.applyQuaternion(this.q).sub(this.gravity).multiplyScalar(G)
    this.linear.lerp(raw, 1 - Math.exp(-2 * Math.PI * this.settings.lowPassHz * dt))
    // A deadband changes acceleration impulse areas and can prevent a return to zero velocity.
    // Use the average of the old and new velocities for the displacement step.
    this.offset.addScaledVector(this.velocity, dt * 0.5)
    this.velocity.addScaledVector(this.linear, dt)
    this.offset.addScaledVector(this.velocity, dt * 0.5)
  }

  private position(): Vector3 {
    const s = this.settings, moved = this.offset.clone().multiplyScalar(s.scale).applyMatrix4(this.room)
    if (s.mode === 'inertial') return moved
    // Where the top edge points, on a sphere of radius REACH, with the calibrated forward at the origin.
    const pen = TOP.clone().applyQuaternion(this.q).applyMatrix4(this.room).add(new Vector3(0, 0, 1)).multiplyScalar(POINTER_REACH)
    return s.mode === 'pointer' ? pen : pen.add(moved)
  }

  private calibrate(gyro: Vector3, accel: Vector3, dt: number, r2: number): TrackerStep | null {
    const w = this.window, a = accel.length()
    const calm = gyro.length() < 0.6 && a > 0.7 && a < 1.3 && (!w.n ||
      (gyro.distanceTo(w.gyro.clone().divideScalar(w.n)) < STILL_GYRO && Math.abs(a - w.accel.length() / w.n) < STILL_ACCEL))
    if (!calm) { this.window = { seconds: 0, n: 0, gyro: new Vector3(), accel: new Vector3() }; return null }
    w.seconds += dt; w.n += 1; w.gyro.add(gyro); w.accel.add(accel)
    if (w.seconds < CALIBRATE) return null
    this.bias.copy(w.gyro).divideScalar(w.n); this.gravity.copy(w.accel).divideScalar(w.n)
    this.calibrating = false; this.stillFor = STILL_FOR; this.q.identity(); this.recentre()
    return { position: this.position(), r2, calibrated: true }
  }

  /** Up is against gravity; forward is where the top edge points now, levelled. */
  private level() {
    const up = this.gravity.clone().normalize()
    const top = TOP.clone().applyQuaternion(this.q)
    if (Math.abs(top.dot(up)) > 0.95) top.set(0, 0, -1).applyQuaternion(this.q)  // held upright: forward is out of the back
    const forward = top.addScaledVector(up, -top.dot(up)).normalize(), right = forward.clone().cross(up)
    // Rows: scene x = right, y = up, z = −forward.
    this.room.set(right.x, right.y, right.z, 0, up.x, up.y, up.z, 0, -forward.x, -forward.y, -forward.z, 0, 0, 0, 0, 1)
  }
}
