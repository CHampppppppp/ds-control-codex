// LAB-DICE: rigid-body dynamics for dice and coins in a closed box (three.js math, no physics library).
//
// A normal throw uses the controller's accelerating, turning frame:
//   · the accelerometer reads the specific force f = a − g at the box, so every body feels −f (gravity when the
//     controller rests, the throw when it is shaken);
//   · the gyro gives the frame's turn rate Ω: Coriolis −2Ω×v, centrifugal −Ω×(Ω×r) and the Euler term −dΩ×r.
// While floating, dice keep their world-space momentum. The same box pose used for rendering moves the
// collision surfaces; its motion changes a die's velocity only at contact.
// Box axes are the sensor's (contracts/lab.ts): x right, y out of the top edge, z out of the face. The viewer looks
// down −z, so a throw comes up towards them.
//
// Each substep: advance the box and prepare the dice → find contacts (vertices against the six walls; body against body by the
// separating-axis test with a clipped contact patch) → push overlaps apart → sequential impulses with restitution
// and Coulomb friction → integrate. Angular momentum is carried through the rotation, so the coin (unequal moments)
// wobbles and precesses as it should.
import { Matrix3, Matrix4, Quaternion, Vector3 } from 'three'
import { FINGER, shapeOf, solidsOf, type Kind, type Shape } from './shapes'

export const G = 9.80665
/** The maximum simulated gravity, as a fraction of Earth gravity. */
const STANDARD_GRAVITY = 0.4
/** Inside of the box, metres: x ±half.x, y ±half.y, z 0…height, its four upright corners rounded to `corner`. The sides are drawn `rim` high; above that they and
 *  the lid are only there to keep a hard throw in, so an ordinary one rises and falls freely. */
export const BOX = { half: { x: 0.07, y: 0.045 }, height: 0.25, rim: 0.045, bevel: 0.008, corner: 0.016 }
export const MAX_BODIES = 6

const STEP = 1 / 600, ITERATIONS = 8
/** What the page lets the player change. */
export interface Tuning {
  /** Times the simulated standard gravity, 0.1 … 1. The throw from shaking is not scaled. */
  gravity: number
  /** Restitution against the box, 0 (dead) … 1 (nothing lost); body against body is a little livelier. */
  bounce: number
  /** Coulomb friction on the floor; body against body is a little less. The sides and lid stay smooth, so little
   *  stays propped against them. */
  friction: number
}
export const defaultTuning: Tuning = { gravity: 1, bounce: 0.42, friction: 0.38 }
export const tuningRange: Record<keyof Tuning, [number, number]> = { gravity: [0.1, 1], bounce: [0, 0.95], friction: [0, 1] }
const SMOOTH = 0.06
/** Gravity is the slow part of the reading: its low-pass over this long (seconds). The rest is the throw. */
const GRAVITY_SETTLE = 0.35
/** Slower approaches do not bounce (resting contact): what gravity adds in a few steps, so it shrinks with gravity
 *  and a body drifting weightless bounces off a wall however slowly it arrives. */
const BOUNCE_ABOVE = 0.12, BOUNCE_ABOVE_LEAST = 0.008
/** Contacts are made this far ahead of touching, so a body at rest keeps its contacts every step. */
const MARGIN = 1e-4, SLOP = 5e-5
const MAX_SPEED = 5, MAX_SPIN = 160
/** Air, per second. The spin's is mostly rolling loss on the floor: it goes with gravity. */
const DAMPING = { linear: 0.05, angular: 0.5, angularAtZeroGravity: 0.04 }
/**
 * The box pose used by the view and by floating contacts. Integrate the reading less gravity for translation,
 * and the gyro for rotation. A spring brings the translation home because accelerometer bias would otherwise
 * accumulate without bound; the rotation also eases home. Position and turn are bounded by reach and lean.
 */
const CARRY = { hz: 0.3, turnHome: 0.5, reach: 0.06, lean: 0.3 }
/** The finger closes on where it is wanted over this long (s), at most this fast (m/s). */
const FINGER_LAG = 0.025, FINGER_SPEED = 2.5
/** Minimum upward speed and clearance above the floor to start floating. */
const FLOAT_LIFT = { speed: 0.15, clearance: 0.002 }
// Stacked bodies keep a little solver noise (a few mm/s at a corner): rest is judged over time, and a noisy step only
// takes some of it back.
const QUIET = { speed: 0.012, spin: 1.5, seconds: 0.4 }
/** A settled box wakes when the controller's reading moves this far (g, rad/s). */
const WAKE = { accel: 0.1, gyro: 0.8 }
/** A throw: some body leaves the floor by this much (m), or ends up with another face on top. A box that is only
 *  nudged — a button pressed, a motor buzzing — wakes and settles again without having been thrown. */
const LIFTED = 0.008
/** When a body is read. A coin: unless it stands on its rim (cosine of the face's angle from up). A die: when its top
 *  is not in doubt — the leading face ahead of the runner-up by this much (cosines); one propped half-way between two
 *  faces against a wall or another die is cocked, as at the table, and is thrown again. */
const READ = { coin: 0.3, lead: 0.12 }

export interface Body {
  shape: Shape
  p: Vector3; q: Quaternion; v: Vector3; w: Vector3
  /** Vertices in the box frame, kept current. */
  world: Vector3[]
  invInertia: Matrix3
  /** Moved from outside (the finger): impulses do not move it. */
  fixed?: boolean
  axes?: Vector3[]; edgeDirs?: Vector3[]
}
/** One report's drive: specific force in g and turn rate in rad/s, box axes. */
export interface Drive { accel: Vector3; gyro: Vector3; floatHeld?: boolean }
export interface Impact { kind: 'wall' | 'body'; /** The contact's normal impulse per unit mass, m/s. */ strength: number; /** −1 left … 1 right. */ pan: number; /** Contact on a side wall, in box coordinates. */ edge?: Vector3 }

interface Contact { a: Body; b: Body | null; mu: number; n: Vector3; point: Vector3; gap: number; target: number; jn: number; jt: Vector3; approach: number }

const WALLS: { n: Vector3; d: number; floor?: boolean }[] = [
  { n: new Vector3(0, 0, 1), d: 0, floor: true }, { n: new Vector3(0, 0, -1), d: -BOX.height },
  { n: new Vector3(1, 0, 0), d: -BOX.half.x }, { n: new Vector3(-1, 0, 0), d: -BOX.half.x },
  { n: new Vector3(0, 1, 0), d: -BOX.half.y }, { n: new Vector3(0, -1, 0), d: -BOX.half.y },
  // Where the floor meets a side, a 45° bevel `bevel` wide, as in a dice tray: a die cannot stay propped in the
  // corner, it slides down onto the floor.
  ...[[1, 0, BOX.half.x], [-1, 0, BOX.half.x], [0, 1, BOX.half.y], [0, -1, BOX.half.y]].map(([x, y, half]) =>
    ({ n: new Vector3(x, y, 1).normalize(), d: -(half - BOX.bevel) * Math.SQRT1_2 })),
]
export const REST: Drive = { accel: new Vector3(0, 0, 1), gyro: new Vector3() }
const PIVOT = new Vector3(0, 0, BOX.rim)

const t1 = new Vector3(), t2 = new Vector3(), t3 = new Vector3(), t4 = new Vector3(), t5 = new Vector3()
const tq = new Quaternion(), rot = new Matrix3(), tm = new Matrix4()

function randomQuaternion(random: () => number): Quaternion {
  const u = random(), a = 2 * Math.PI * random(), b = 2 * Math.PI * random()
  return new Quaternion(Math.sqrt(1 - u) * Math.sin(a), Math.sqrt(1 - u) * Math.cos(a), Math.sqrt(u) * Math.sin(b), Math.sqrt(u) * Math.cos(b))
}

export class DiceWorld {
  bodies: Body[] = []
  kind: Kind = 'd6'
  /** Every body has been at rest long enough: nothing moves until the controller does. */
  settled = false
  /** Seconds simulated since the last throw or wake. */
  elapsed = 0
  /** Since it last lay at rest, something has really been thrown (`LIFTED`), not just nudged: its reading is a new one. */
  thrown = true
  private rest: { z: number; top: number }[] = []
  /** A finger in the box (the touchpad): an upright post standing on the floor that follows where the finger is and
   *  pushes whatever it meets; a quick stroke flicks. Null while no finger is down. */
  finger: Body | null = null
  private fingerAt: Vector3 | null = null
  /** Hits since the caller last emptied it. */
  impacts: Impact[] = []
  /** The fastest rolling or sliding along a surface since the caller last zeroed it: how fast (m/s at the body's
   *  rim) and where (−1 left … 1 right). A coin spinning down on its rim counts by its spin. */
  rolling = { speed: 0, pan: 0 }
  /** Gravity, bounce and friction; change them at any time (`retune`). */
  tuning: Tuning = { ...defaultTuning }
  /** The slow part of the reading (g): which way is down, and how hard. */
  private down = REST.accel.clone()
  /** The box's displacement (m) and turn (a rotation vector, rad) from home, in the box's axes: `CARRY`. */
  readonly box = { offset: new Vector3(), turn: new Vector3(), rotation: new Quaternion() }
  /** Map points from the previous box pose into the current pose. */
  private boxDelta = { shift: new Vector3(), rotation: new Quaternion(), spin: new Vector3() }
  private carried = { at: new Vector3(), speed: new Vector3(), turn: new Vector3(), down: REST.accel.clone() }
  private floating = false
  /** Effective gravity as a fraction of Earth gravity. */
  get gravity() { return this.floating ? 0 : this.tuning.gravity * STANDARD_GRAVITY }
  private quiet = 0
  private restAccel = new Vector3()
  private lastGyro = new Vector3()
  private held: Drive = { accel: REST.accel.clone(), gyro: new Vector3() }
  private left = 0

  constructor(kind: Kind = 'd6', count = 1, private random: () => number = Math.random) { this.reset(kind, count) }

  /** New bodies, dropped from the middle of the box with a random attitude. */
  reset(kind: Kind, count: number) {
    const solids = solidsOf(kind, Math.max(1, Math.min(MAX_BODIES, Math.round(count)))), n = solids.length
    this.releaseFloat()
    this.kind = kind
    const columns = Math.min(n, 3), rows = Math.ceil(n / columns), r = this.random
    this.bodies = solids.map((shape, i) => {
      const body: Body = {
        shape, q: randomQuaternion(r), invInertia: new Matrix3(), world: shape.vertices.map(v => v.clone()),
        p: new Vector3(((i % columns) - (columns - 1) / 2) * 0.045, ((rows - 1) / 2 - Math.floor(i / columns)) * 0.045, BOX.rim),
        v: new Vector3((r() - 0.5) * 0.4, (r() - 0.5) * 0.4, 0), w: new Vector3(r() - 0.5, r() - 0.5, r() - 0.5).multiplyScalar(12),
      }
      this.refresh(body)
      return body
    })
    this.wake()
    this.thrown = true
  }

  /** A throw without the controller: every body is tossed up with a random spin. */
  toss() {
    const r = this.random
    for (const body of this.bodies) {
      const heading = 2 * Math.PI * r()
      body.v.set(Math.cos(heading) * (0.4 + r()), Math.sin(heading) * (0.4 + r()), 1.1 + 0.8 * r())
      // A coin is flipped about a diameter; a die tumbles about anything.
      if (body.shape.kind === 'coin') body.w.set(Math.cos(heading), Math.sin(heading), 0.15 * (r() - 0.5)).applyQuaternion(body.q).multiplyScalar(70 + 50 * r())
      else body.w.set(r() - 0.5, r() - 0.5, r() - 0.5).normalize().multiplyScalar(25 + 25 * r())
    }
    this.wake()
    this.thrown = true
  }

  /** How much is going on, 0 (at rest) … 1: the fastest body's speed, rim speed counted in. */
  get stir(): number {
    if (this.settled) return 0
    return Math.min(1, Math.max(0, ...this.bodies.map(body => body.v.length() + body.w.length() * body.shape.radius)) / 1.2)
  }

  /** The value facing up on each body; 0 for a coin standing on its rim or a die whose top is in doubt. */
  results(): number[] {
    return this.bodies.map(body => {
      let best = -Infinity, second = -Infinity, value = 0
      for (const read of body.shape.reads) {
        const up = t1.copy(read.dir).applyQuaternion(body.q).z
        if (up > best) { second = best; best = up; value = read.value } else if (up > second) second = up
      }
      return (body.shape.kind === 'coin' ? best >= READ.coin : best - second >= READ.lead) ? value : 0
    })
  }

  /** Advances `seconds`, driven by the reports that arrived during them (oldest first; none: the last one holds). */
  advance(seconds: number, drives: Drive[] = []) {
    const held = this.held
    const latest = drives.at(-1)
    if (latest) { held.accel.copy(latest.accel); held.gyro.copy(latest.gyro); held.floatHeld = latest.floatHeld }
    if (this.settled) {
      if (!(drives.length ? drives : [held]).some(drive => drive.accel.distanceTo(this.restAccel) > WAKE.accel || drive.gyro.length() > WAKE.gyro)) {
        this.lastGyro.copy(held.gyro)
        // Nothing is moving, but the finger still goes where it is put (it wakes the box when it comes near something).
        if (this.finger && this.fingerAt) { t1.subVectors(this.fingerAt, this.finger.p); this.finger.p.add(t1); for (const v of this.finger.world) v.add(t1); this.finger.v.set(0, 0, 0) }
      } else this.wake()
    }
    this.left += Math.min(seconds, 0.1)
    const steps = Math.floor(this.left / STEP)
    this.left -= steps * STEP
    for (let i = 0; i < steps; i++) {
      const drive = drives.length ? drives[Math.min(drives.length - 1, Math.floor(i * drives.length / steps))] : held
      if (!this.settled) this.substep(STEP, drive)
      else this.carry(drive)
    }
  }

  /**
   * Where the finger is: a point of the floor (metres, box axes), or null when it lifts. It comes down where it
   * touches and from then on is drawn towards each new point as fast as a finger moves, so a stroke carries its
   * speed into what it hits. What it disturbs wakes; whether that is a throw is decided as always (`thrown`).
   */
  touch(point: { x: number; y: number } | null) {
    if (!point) { this.finger = null; this.fingerAt = null; return }
    const reach = { x: BOX.half.x - BOX.bevel - FINGER.radius, y: BOX.half.y - BOX.bevel - FINGER.radius }
    const at = new Vector3(Math.max(-reach.x, Math.min(reach.x, point.x)), Math.max(-reach.y, Math.min(reach.y, point.y)), FINGER.height / 2)
    if (!this.finger) {
      const shape = shapeOf('finger')
      this.finger = { shape, p: at.clone(), q: new Quaternion(), v: new Vector3(), w: new Vector3(), world: shape.vertices.map(v => v.clone()), invInertia: new Matrix3().set(0, 0, 0, 0, 0, 0, 0, 0, 0), fixed: true }
      this.finger.world.forEach((v, i) => v.copy(shape.vertices[i]).add(at))
    }
    this.fingerAt = at
    if (this.settled && this.bodies.some(body => body.p.distanceTo(at) < body.shape.radius + FINGER.radius + 0.004)) this.wake()
  }

  /** Release the chord, including when the capture ends. Keep the dice's momentum and pending result. */
  releaseFloat() {
    this.held.floatHeld = false
    this.stopFloating()
  }

  private stopFloating() {
    if (!this.floating) return
    this.changeVelocityFrame(-1)
    this.floating = false
    this.quiet = 0
  }

  /** Entering/leaving float converts relative velocities to/from inertial velocities in box axes. */
  private changeVelocityFrame(direction: 1 | -1) {
    for (const body of this.bodies) {
      body.v.addScaledVector(this.wallVelocity(body.p, t3), direction)
      body.w.addScaledVector(this.boxDelta.spin, direction)
    }
  }

  private wallVelocity(point: Vector3, out: Vector3): Vector3 {
    const { shift, rotation } = this.boxDelta
    return out.copy(point).applyQuaternion(rotation).add(shift).negate().add(point).divideScalar(STEP)
  }

  /** New gravity, bounce or friction: what lies at rest may not stay there. */
  retune(tuning: Partial<Tuning>) {
    for (const key of Object.keys(tuningRange) as (keyof Tuning)[]) {
      const value = tuning[key], [low, high] = tuningRange[key]
      if (value !== undefined && Number.isFinite(value)) this.tuning[key] = Math.max(low, Math.min(high, value))
    }
    if (!this.floating) this.wake()
  }

  /** Move the rendered and physical box together through one substep. */
  private carry(drive: Drive) {
    const { at, speed, turn, down } = this.carried
    const { offset, rotation } = this.box
    const delta = this.boxDelta, h = STEP, w = 2 * Math.PI * CARRY.hz
    delta.shift.copy(offset)
    delta.rotation.copy(rotation)
    down.lerp(drive.accel, 1 - Math.exp(-h / GRAVITY_SETTLE))
    speed.addScaledVector(t1.subVectors(drive.accel, down), G * h).addScaledVector(speed, -2 * w * h).addScaledVector(at, -w * w * h)
    at.addScaledVector(speed, h)
    turn.addScaledVector(drive.gyro, h).multiplyScalar(Math.exp(-h / CARRY.turnHome))

    const eased = (from: Vector3, to: Vector3, limit: number) => {
      const d = from.length()
      to.copy(from)
      if (d > 1e-9) to.multiplyScalar(limit * Math.tanh(d / limit) / d)
    }
    eased(at, offset, CARRY.reach)
    eased(turn, this.box.turn, CARRY.lean)
    const angle = this.box.turn.length()
    if (angle > 1e-6) rotation.setFromAxisAngle(t1.copy(this.box.turn).divideScalar(angle), angle)
    else rotation.identity()
    const inverse = tq.copy(rotation).invert()
    delta.shift.sub(offset).applyQuaternion(inverse)
    delta.rotation.premultiply(inverse)
    delta.spin.set(-delta.rotation.x, -delta.rotation.y, -delta.rotation.z)
    const sine = delta.spin.length()
    if (sine > 0) delta.spin.multiplyScalar(2 * Math.atan2(sine, delta.rotation.w) / (sine * h))
  }

  private wake() {
    this.settled = false; this.quiet = 0; this.elapsed = 0
    this.thrown = false
    this.rest = this.bodies.map(body => ({ z: body.p.z, top: this.top(body) }))
  }
  /** Which of the body's readable directions is uppermost. */
  private top(body: Body): number {
    let best = -Infinity, at = 0
    body.shape.reads.forEach((read, i) => { const up = t1.copy(read.dir).applyQuaternion(body.q).z; if (up > best) { best = up; at = i } })
    return at
  }
  private get bounceAbove() { return Math.max(BOUNCE_ABOVE_LEAST, BOUNCE_ABOVE * this.gravity) }

  private refresh(body: Body) {
    const { shape, world, q, p } = body
    for (let i = 0; i < world.length; i++) world[i].copy(shape.vertices[i]).applyQuaternion(q).add(p)
    // R · diag(1/I) · Rᵀ
    const e = rot.setFromMatrix4(tm.makeRotationFromQuaternion(q)).elements, inv = shape.inertia, out = body.invInertia.elements
    for (let row = 0; row < 3; row++) for (let column = 0; column < 3; column++) {
      out[column * 3 + row] = e[row] * e[column] / inv.x + e[3 + row] * e[3 + column] / inv.y + e[6 + row] * e[6 + column] / inv.z
    }
    body.axes = undefined; body.edgeDirs = undefined
  }

  private shift(body: Body, by: Vector3) { body.p.add(by); for (const v of body.world) v.add(by) }

  private substep(h: number, drive: Drive) {
    const omega = drive.gyro, dOmega = t4.subVectors(omega, this.lastGyro)
    if (!drive.floatHeld) this.stopFloating()
    else if (!this.floating && this.bodies.some(body =>
      body.v.z >= FLOAT_LIFT.speed && body.world.every(vertex => vertex.z > FLOAT_LIFT.clearance))) {
      this.changeVelocityFrame(1)
      this.floating = true
      this.thrown = true
    }
    this.carry(drive)
    this.down.lerp(drive.accel, 1 - Math.exp(-h / GRAVITY_SETTLE))
    if (this.floating) this.rebaseFloatingBodies()
    else this.applyFrameForces(h, drive, dOmega)
    this.lastGyro.copy(omega)
    // The finger goes where it is going, no faster than a hand, and nothing pushes it back.
    const finger = this.finger
    if (finger && this.fingerAt) {
      finger.v.subVectors(this.fingerAt, finger.p).divideScalar(FINGER_LAG).clampLength(0, FINGER_SPEED)
      t1.copy(finger.v).multiplyScalar(h)
      finger.p.add(t1); for (const v of finger.world) v.add(t1)
      finger.axes = undefined; finger.edgeDirs = undefined
    }
    const contacts: Contact[] = []
    for (const body of this.bodies) this.wallContacts(body, h, contacts)
    if (finger && !this.floating) for (const body of this.bodies) this.bodyContacts(body, finger, contacts)
    for (let i = 0; i < this.bodies.length; i++) for (let j = i + 1; j < this.bodies.length; j++) this.bodyContacts(this.bodies[i], this.bodies[j], contacts)
    this.solve(contacts)
    for (const contact of contacts) {
      if (!contact.b && contact.jn > 0) {
        const { a } = contact
        const speed = this.floating
          ? Math.max(t1.copy(a.v).sub(this.wallVelocity(a.p, t3)).length(), t2.copy(a.w).sub(this.boxDelta.spin).length() * a.shape.radius * 0.6)
          : Math.max(a.v.length(), a.w.length() * a.shape.radius * 0.6)
        if (speed > this.rolling.speed) { this.rolling.speed = speed; this.rolling.pan = Math.max(-1, Math.min(1, contact.a.p.x / BOX.half.x)) }
      }
      if (contact.approach < -this.bounceAbove && contact.jn > 0) {
        const sideHit = !contact.b && (contact.n.x !== 0 || contact.n.y !== 0)
        this.impacts.push({ kind: contact.b ? 'body' : 'wall', strength: contact.jn,
          pan: Math.max(-1, Math.min(1, contact.point.x / BOX.half.x)), edge: sideHit ? contact.point : undefined })
      }
    }

    let quiet = true
    for (const body of this.bodies) {
      body.p.addScaledVector(body.v, h)
      const spin = body.w.length()
      if (spin > 0) {
        // Angular momentum L = R·I·Rᵀ·ω is what a free body keeps; ω follows the new attitude.
        const momentum = t1.copy(body.w).applyQuaternion(tq.copy(body.q).invert()).multiply(body.shape.inertia).applyQuaternion(body.q)
        body.q.premultiply(tq.setFromAxisAngle(t2.copy(body.w).divideScalar(spin), spin * h)).normalize()
        body.w.copy(momentum).applyQuaternion(tq.copy(body.q).invert()).divide(body.shape.inertia).applyQuaternion(body.q)
      }
      this.refresh(body)
      if (body.v.length() > QUIET.speed || body.w.length() > QUIET.spin) quiet = false
    }
    if (!this.thrown) this.thrown = this.bodies.some((body, i) => !this.rest[i] || body.p.z > this.rest[i].z + LIFTED || this.top(body) !== this.rest[i].top)
    this.elapsed += h
    this.quiet = quiet ? this.quiet + h : Math.max(0, this.quiet - 3 * h)
    if (this.quiet >= QUIET.seconds && !this.floating) {
      this.settled = true; this.restAccel.copy(drive.accel); this.down.copy(drive.accel)
      for (const body of this.bodies) { body.v.set(0, 0, 0); body.w.set(0, 0, 0) }
    }
  }

  private rebaseFloatingBodies() {
    const { shift, rotation } = this.boxDelta
    for (const body of this.bodies) {
      body.p.applyQuaternion(rotation).add(shift)
      body.q.premultiply(rotation)
      body.v.applyQuaternion(rotation)
      body.w.applyQuaternion(rotation)
      this.refresh(body)
    }
  }

  private applyFrameForces(h: number, { accel, gyro: omega }: Drive, dOmega: Vector3) {
    const gravity = this.gravity
    const linear = Math.exp(-DAMPING.linear * h)
    const angular = Math.exp(-(DAMPING.angularAtZeroGravity + (DAMPING.angular - DAMPING.angularAtZeroGravity) * gravity) * h)
    const force = t5.copy(accel).addScaledVector(this.down, gravity - 1)
    for (const body of this.bodies) {
      const r = t1.subVectors(body.p, PIVOT)
      body.v.addScaledVector(force, -G * h)
      body.v.addScaledVector(t2.crossVectors(omega, body.v), -2 * h)
      body.v.addScaledVector(t2.crossVectors(omega, t3.crossVectors(omega, r)), -h)
      body.v.sub(t2.crossVectors(dOmega, r))
      body.w.addScaledVector(t2.crossVectors(omega, body.w), -h).sub(dOmega)
      body.v.multiplyScalar(linear).clampLength(0, MAX_SPEED)
      body.w.multiplyScalar(angular).clampLength(0, MAX_SPIN)
    }
  }

  private contact(a: Body, b: Body | null, mu: number, n: Vector3, point: Vector3, gap: number, h: number | null): Contact {
    const approach = this.relative(a, b, point, t1).dot(n)
    const bounce = approach < -this.bounceAbove ? -Math.min(0.98, this.tuning.bounce * (b ? 1.2 : 1)) * approach : 0
    // Not yet touching: it may close the gap this step, no more.
    return { a, b, mu, n, point, gap, approach, jn: 0, jt: new Vector3(), target: bounce > 0 ? bounce : h && gap > 0 ? -gap / h : 0 }
  }

  private wallContacts(body: Body, h: number, contacts: Contact[]) {
    for (const wall of WALLS) {
      if (wall.n.dot(body.p) - wall.d > body.shape.radius + MARGIN) continue
      let deepest = 0
      for (const v of body.world) deepest = Math.min(deepest, wall.n.dot(v) - wall.d)
      if (deepest < 0) this.shift(body, t1.copy(wall.n).multiplyScalar(-deepest))
      for (const v of body.world) {
        const gap = wall.n.dot(v) - wall.d
        if (gap < MARGIN) contacts.push(this.contact(body, null, wall.floor ? this.tuning.friction : Math.min(SMOOTH, this.tuning.friction), wall.n, v.clone(), gap, h))
      }
    }
    // The rounded corners: inside a quarter cylinder about each corner's centre line.
    const cx = BOX.half.x - BOX.corner, cy = BOX.half.y - BOX.corner, reach = body.shape.radius + MARGIN
    if (Math.abs(body.p.x) + reach < cx || Math.abs(body.p.y) + reach < cy) return
    /** How far `v` is inside the corner's curve (negative: through it), and the way back in, into `t1`. */
    const curve = (v: Vector3): number | null => {
      const ax = Math.abs(v.x) - cx, ay = Math.abs(v.y) - cy
      if (ax <= 0 || ay <= 0) return null
      const d = Math.hypot(ax, ay)
      t1.set(-Math.sign(v.x) * ax / d, -Math.sign(v.y) * ay / d, 0)
      return BOX.corner - d
    }
    let deepest = 0
    const back = new Vector3()
    for (const v of body.world) { const gap = curve(v); if (gap !== null && gap < deepest) { deepest = gap; back.copy(t1) } }
    if (deepest < 0) this.shift(body, back.multiplyScalar(-deepest))
    for (const v of body.world) {
      const gap = curve(v)
      if (gap !== null && gap < MARGIN) contacts.push(this.contact(body, null, Math.min(SMOOTH, this.tuning.friction), t1.clone(), v.clone(), gap, h))
    }
  }

  private bodyContacts(a: Body, b: Body, contacts: Contact[]) {
    const reach = a.shape.radius + b.shape.radius
    if (a.p.distanceToSquared(b.p) > reach * reach) return
    const hit = collide(a, b)
    if (!hit) return
    const push = Math.max(0, hit.depth - SLOP) * 0.4
    // What cannot be moved gives its share to the other.
    if (push && b.fixed) this.shift(a, t1.copy(hit.n).multiplyScalar(push * 2))
    else if (push) { this.shift(a, t1.copy(hit.n).multiplyScalar(push)); this.shift(b, t1.copy(hit.n).multiplyScalar(-push)) }
    for (const point of hit.points) contacts.push(this.contact(a, b, this.tuning.friction * 0.8, hit.n, point, 0, null))
  }

  /** Velocity of `a` at `point` relative to `b` (or to the box). */
  private relative(a: Body, b: Body | null, point: Vector3, out: Vector3): Vector3 {
    out.subVectors(point, a.p).cross(a.w).negate().add(a.v)   // v + ω × r
    if (b) out.sub(t2.subVectors(point, b.p).cross(b.w).negate().add(b.v))
    else if (this.floating) out.sub(this.wallVelocity(point, t3))
    return out
  }

  /** 1 / effective mass for an impulse along `dir` at the contact (unit masses). */
  private compliance(contact: Contact, dir: Vector3): number {
    let k = 0
    for (const body of [contact.a, contact.b]) {
      if (!body || body.fixed) continue
      const arm = t2.subVectors(contact.point, body.p).cross(dir)
      k += 1 + arm.dot(t3.copy(arm).applyMatrix3(body.invInertia))
    }
    return k
  }

  private apply(contact: Contact, impulse: Vector3) {
    const { a, b, point } = contact
    a.v.add(impulse); a.w.add(t2.subVectors(point, a.p).cross(impulse).applyMatrix3(a.invInertia))
    if (b && !b.fixed) { b.v.sub(impulse); b.w.sub(t2.subVectors(point, b.p).cross(impulse).applyMatrix3(b.invInertia)) }
  }

  private solve(contacts: Contact[]) {
    const velocity = new Vector3(), impulse = new Vector3(), tangent = new Vector3(), next = new Vector3()
    for (let pass = 0; pass < ITERATIONS; pass++) for (const contact of contacts) {
      const { n, mu } = contact
      let vn = this.relative(contact.a, contact.b, contact.point, velocity).dot(n)
      const jn = Math.max(0, contact.jn + (contact.target - vn) / this.compliance(contact, n))
      this.apply(contact, impulse.copy(n).multiplyScalar(jn - contact.jn))
      contact.jn = jn

      vn = this.relative(contact.a, contact.b, contact.point, velocity).dot(n)
      tangent.copy(velocity).addScaledVector(n, -vn)
      const slide = tangent.length()
      if (slide < 1e-9) continue
      tangent.divideScalar(slide)
      next.copy(contact.jt).addScaledVector(tangent, -slide / this.compliance(contact, tangent))
      next.addScaledVector(n, -next.dot(n)).clampLength(0, mu * contact.jn)
      this.apply(contact, impulse.subVectors(next, contact.jt))
      contact.jt.copy(next)
    }
  }
}


// ── Body against body ────────────────────────────────────────────────────────────────────────────────────────────

const span = (points: Vector3[], axis: Vector3): [number, number] => {
  let low = Infinity, high = -Infinity
  for (const point of points) { const d = point.dot(axis); if (d < low) low = d; if (d > high) high = d }
  return [low, high]
}

/** Features closer than this to the touching plane are part of the contact patch. */
const PATCH = 3e-4

/**
 * Separating-axis test for two convex solids: face normals of both and the cross products of their edges. If no
 * axis separates them, the one with the least overlap is the contact normal (`n` pushes `a` away from `b`), and the
 * contact patch is where the two touching features (corner, edge or face) overlap.
 */
export function collide(a: Body, b: Body): { n: Vector3; depth: number; points: Vector3[] } | null {
  a.axes ??= a.shape.axes.map(axis => axis.clone().applyQuaternion(a.q)); a.edgeDirs ??= a.shape.edgeDirs.map(dir => dir.clone().applyQuaternion(a.q))
  b.axes ??= b.shape.axes.map(axis => axis.clone().applyQuaternion(b.q)); b.edgeDirs ??= b.shape.edgeDirs.map(dir => dir.clone().applyQuaternion(b.q))
  const n = new Vector3(), axis = new Vector3()
  let depth = Infinity
  const test = (candidate: Vector3, edge: boolean): boolean => {
    const [lowA, highA] = span(a.world, candidate), [lowB, highB] = span(b.world, candidate)
    const below = highA - lowB, above = highB - lowA      // a under b along the axis, or over it
    if (below <= 0 || above <= 0) return false
    const overlap = Math.min(below, above)
    // An edge pair must be clearly better than a face: faces give the steadier patch.
    if ((edge ? overlap * 1.05 + 2e-5 : overlap) < depth) { depth = overlap; n.copy(candidate).multiplyScalar(below < above ? -1 : 1) }
    return true
  }
  for (const candidate of a.axes) if (!test(candidate, false)) return null
  for (const candidate of b.axes) if (!test(candidate, false)) return null
  for (const da of a.edgeDirs) for (const db of b.edgeDirs) {
    if (axis.crossVectors(da, db).lengthSq() < 1e-8) continue
    if (!test(axis.normalize(), true)) return null
  }

  // The touching features: a's lowest points along n, b's highest.
  const lowA = span(a.world, n)[0], highB = span(b.world, n)[1]
  const fa = a.world.filter(point => point.dot(n) < lowA + PATCH), fb = b.world.filter(point => point.dot(n) > highB - PATCH)
  const level = (lowA + highB) / 2
  const onPlane = (point: Vector3) => point.clone().addScaledVector(n, level - point.dot(n))
  let points: Vector3[]
  if (fa.length === 1) points = [onPlane(fa[0])]
  else if (fb.length === 1) points = [onPlane(fb[0])]
  else if (fa.length === 2 && fb.length === 2) points = [onPlane(closest(fa[0], fa[1], fb[0], fb[1]))]
  else {
    const u = new Vector3(1, 0, 0); if (Math.abs(n.x) > 0.9) u.set(0, 1, 0)
    u.addScaledVector(n, -u.dot(n)).normalize()
    const v = new Vector3().crossVectors(n, u)
    const flat = (feature: Vector3[]) => ordered(feature.map(point => [point.dot(u), point.dot(v)] as Point))
    const [subject, clip] = fa.length <= fb.length ? [flat(fa), flat(fb)] : [flat(fb), flat(fa)]
    const patch = clipped(subject, clip)
    const use = patch.length ? patch : [subject.reduce<Point>((sum, point) => [sum[0] + point[0] / subject.length, sum[1] + point[1] / subject.length], [0, 0])]
    points = use.map(([x, y]) => new Vector3().addScaledVector(u, x).addScaledVector(v, y).addScaledVector(n, level))
  }
  return { n, depth, points }
}

type Point = [number, number]

/** Counter-clockwise around the centre (a convex outline's corners). */
function ordered(points: Point[]): Point[] {
  if (points.length < 3) return points
  const cx = points.reduce((sum, p) => sum + p[0], 0) / points.length, cy = points.reduce((sum, p) => sum + p[1], 0) / points.length
  return [...points].sort((p, q) => Math.atan2(p[1] - cy, p[0] - cx) - Math.atan2(q[1] - cy, q[0] - cx))
}

/** Sutherland–Hodgman: the part of `subject` (a polygon or a segment) inside the convex polygon `clip`. */
function clipped(subject: Point[], clip: Point[]): Point[] {
  let out = subject
  const closedLoop = subject.length > 2
  for (let i = 0; i < clip.length && out.length; i++) {
    const [ax, ay] = clip[i], [bx, by] = clip[(i + 1) % clip.length]
    const side = (p: Point) => (bx - ax) * (p[1] - ay) - (by - ay) * (p[0] - ax)
    const input = out; out = []
    const last = closedLoop ? input.length : input.length - 1
    if (!closedLoop && side(input[0]) >= 0) out.push(input[0])
    for (let k = 0; k < last; k++) {
      const from = input[closedLoop ? (k + input.length - 1) % input.length : k], to = input[closedLoop ? k : k + 1]
      const sf = side(from), st = side(to)
      if ((sf >= 0) !== (st >= 0)) { const f = sf / (sf - st); out.push([from[0] + (to[0] - from[0]) * f, from[1] + (to[1] - from[1]) * f]) }
      if (st >= 0) out.push(to)
    }
  }
  return out
}

/** The midpoint of the shortest bridge between segments p1–q1 and p2–q2. */
function closest(p1: Vector3, q1: Vector3, p2: Vector3, q2: Vector3): Vector3 {
  const d1 = q1.clone().sub(p1), d2 = q2.clone().sub(p2), r = p1.clone().sub(p2)
  const a = d1.lengthSq(), e = d2.lengthSq(), f = d2.dot(r), c = d1.dot(r), b = d1.dot(d2)
  const denominator = a * e - b * b
  let s = denominator > 1e-18 ? Math.max(0, Math.min(1, (b * f - c * e) / denominator)) : 0.5
  let t = (b * s + f) / e
  if (t < 0) { t = 0; s = Math.max(0, Math.min(1, -c / a)) } else if (t > 1) { t = 1; s = Math.max(0, Math.min(1, (b - c) / a)) }
  return p1.clone().addScaledVector(d1, s).add(p2.clone().addScaledVector(d2, t)).multiplyScalar(0.5)
}
