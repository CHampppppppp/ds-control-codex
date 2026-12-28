import { describe, expect, it } from 'vitest'
import { Vector3 } from 'three'
import { BOX, DiceWorld, G, MAX_BODIES, REST, collide, type Drive } from './physics'
import { shapeOf, solidsOf, type Kind, type Solid } from './shapes'

const solids: Solid[] = ['d4', 'd6', 'd8', 'd10', 'd10t', 'd12', 'd20', 'coin']
const kinds: Kind[] = ['d4', 'd6', 'd8', 'd10', 'd12', 'd20', 'd100', 'coin']

/** mulberry32 */
function seeded(seed: number) {
  let a = seed >>> 0
  return () => {
    a = (a + 0x6d2b79f5) >>> 0
    let t = a
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

function settle(world: DiceWorld, limit = 20): number {
  let seconds = 0
  while (!world.settled && seconds < limit) { world.advance(1 / 60); seconds += 1 / 60 }
  return seconds
}

const inside = (world: DiceWorld, tolerance = 1e-4) => world.bodies.every(body => body.world.every(v => {
  const ax = Math.abs(v.x) - (BOX.half.x - BOX.corner), ay = Math.abs(v.y) - (BOX.half.y - BOX.corner)
  return Math.abs(v.x) <= BOX.half.x + tolerance && Math.abs(v.y) <= BOX.half.y + tolerance && v.z >= -tolerance && v.z <= BOX.height + tolerance &&
    (ax <= 0 || ay <= 0 || Math.hypot(ax, ay) <= BOX.corner + tolerance)
}))

describe('shapes', () => {
  const counts: Record<Solid, [number, number, number]> = { d4: [4, 4, 6], d6: [8, 6, 12], d8: [6, 8, 12], d10: [12, 10, 20], d10t: [12, 10, 20], d12: [20, 12, 30], d20: [12, 20, 30], coin: [40, 22, 60] }
  it.each(solids)('%s has the right vertices, faces and edges', kind => {
    const shape = shapeOf(kind)
    expect([shape.vertices.length, shape.faces.length, shape.edges.length]).toEqual(counts[kind])
    shape.normals.forEach((normal, i) => {
      expect(normal.length()).toBeCloseTo(1)
      expect(normal.dot(shape.vertices[shape.faces[i][0]])).toBeGreaterThan(0)
    })
  })
  it('prints the ten-sided dice 0–9 and 00–90 on flat kites, opposite faces adding up to 9', () => {
    for (const [kind, tens] of [['d10', false], ['d10t', true]] as const) {
      const shape = shapeOf(kind)
      expect(shape.faces.every(face => face.length === 4)).toBe(true)
      expect([...shape.faceValues].sort((a, b) => a - b)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
      shape.normals.forEach((normal, i) => {
        const opposite = shape.normals.findIndex(other => other.dot(normal) < -0.999)
        expect(Number(shape.faceText![i]) + Number(shape.faceText![opposite])).toBe(tens ? 90 : 9)
        expect(shape.faceText![i]).toBe(tens ? `${shape.faceValues[i] % 10}0` : String(shape.faceValues[i] % 10))
      })
      expect(shape.inertia.x).toBeCloseTo(shape.inertia.y, 10)
    }
    expect(solidsOf('d100', 1).map(shape => shape.kind)).toEqual(['d10t', 'd10']); expect(solidsOf('d8', 3).length).toBe(3)
  })
  it('gives a cube s²/6 and a disc r²/2 about its axis', () => {
    const cube = shapeOf('d6').inertia
    for (const axis of ['x', 'y', 'z'] as const) expect(cube[axis]).toBeCloseTo(0.016 ** 2 / 6, 10)
    const coin = shapeOf('coin').inertia
    expect(coin.z / (0.0125 ** 2 / 2)).toBeGreaterThan(0.9)
    expect(coin.z / (0.0125 ** 2 / 2)).toBeLessThan(1)        // a 20-gon is a little less than the disc
    expect(coin.x).toBeCloseTo(coin.y, 10)
    expect(coin.x).toBeLessThan(coin.z * 0.6)
  })
  it('numbers opposite faces to add up to one more than the faces', () => {
    for (const kind of ['d6', 'd8', 'd12', 'd20'] as const) {
      const shape = shapeOf(kind), n = shape.faces.length
      expect([...shape.faceValues].sort((a, b) => a - b)).toEqual(Array.from({ length: n }, (_, i) => i + 1))
      shape.normals.forEach((normal, i) => {
        const opposite = shape.normals.findIndex(other => other.dot(normal) < -0.999)
        expect(shape.faceValues[i] + shape.faceValues[opposite]).toBe(n + 1)
      })
    }
  })
})

describe('dynamics', () => {
  it.each(kinds)('a thrown %s comes to rest inside the box, on the floor, and is nearly always read', kind => {
    const world = new DiceWorld(kind, 1, seeded(7))
    let read = 0
    for (let i = 0; i < 12; i++) {
      world.toss()
      expect(settle(world)).toBeLessThan(20)
      expect(inside(world)).toBe(true)
      expect(Math.min(...world.bodies[0].world.map(v => v.z))).toBeLessThan(BOX.bevel)
      const value = world.results()[0]
      expect(value).toBeLessThanOrEqual(world.bodies[0].shape.reads.length)
      if (value) read += 1          // 0: cocked (its top is in doubt), not read
    }
    expect(read).toBeGreaterThanOrEqual(10)
  })

  it('reads a die that lies flat or leans a little, not one balanced between two faces', () => {
    const world = new DiceWorld('d6', 1, seeded(1))
    const body = world.bodies[0]
    const tilted = (degrees: number) => { body.q.setFromAxisAngle(new Vector3(1, 0, 0), degrees * Math.PI / 180); return world.results()[0] }
    const flat = tilted(0)
    expect(flat).toBeGreaterThan(0)
    expect(tilted(20)).toBe(flat)
    expect(tilted(45)).toBe(0)
    expect(tilted(43)).toBe(0)
  })

  it('never gains energy from a bounce', () => {
    const world = new DiceWorld('d6', 1, seeded(3))
    const body = world.bodies[0]
    body.v.set(0, 0, 0); body.w.set(0, 0, 0)
    const energy = () => G * world.gravity * body.p.z + body.v.lengthSq() / 2 + body.w.clone().multiply(body.shape.inertia).dot(body.w) / 2
    let highest = energy()
    for (let i = 0; i < 600 && !world.settled; i++) {
      world.advance(1 / 240)
      expect(energy()).toBeLessThanOrEqual(highest + 1e-4)
      highest = Math.min(highest, energy() + 1e-4)
    }
  })

  it('keeps a free coin\'s angular momentum while it wobbles', () => {
    const world = new DiceWorld('coin', 1, seeded(5))
    const body = world.bodies[0]
    body.p.set(0, 0, 0.1); body.v.set(0, 0, 0.3); body.w.set(30, 4, 9)
    const momentum = () => body.w.clone().applyQuaternion(body.q.clone().invert()).multiply(body.shape.inertia).applyQuaternion(body.q)
    const before = momentum(), weightless: Drive = { accel: new Vector3(), gyro: new Vector3() }
    const spin = body.w.clone()
    world.advance(0.05, [weightless])
    expect(momentum().distanceTo(before) / before.length()).toBeLessThan(0.05)     // only the air's damping
    expect(body.w.distanceTo(spin)).toBeGreaterThan(1)                             // ω itself moves: it precesses
  })

  it(`keeps ${MAX_BODIES} bodies apart and in the box`, () => {
    for (const kind of ['d6', 'd20', 'coin'] as const) {
      const world = new DiceWorld(kind, MAX_BODIES, seeded(11))
      world.toss()
      expect(settle(world, 30)).toBeLessThan(30)
      expect(inside(world)).toBe(true)
      for (let i = 0; i < MAX_BODIES; i++) for (let j = i + 1; j < MAX_BODIES; j++) {
        const hit = collide(world.bodies[i], world.bodies[j])
        if (hit) expect(hit.depth).toBeLessThan(4e-4)
      }
    }
  })

  it('lets a throw rise and fall freely: the lid is far above', () => {
    const world = new DiceWorld('d6', 1, seeded(8))
    settle(world)
    const body = world.bodies[0]
    world.toss(); body.v.set(0, 0, 1.0); body.w.set(0, 0, 0)
    world.impacts.length = 0
    let top = 0
    for (let i = 0; i < 36; i++) { world.advance(1 / 120); top = Math.max(top, body.p.z) }      // 0.3 s: still in the air
    // v² / (2 × 0.4g) = 12.7 cm above where it lay, less a little air.
    expect(top).toBeGreaterThan(0.12)
    expect(top).toBeLessThan(0.145)
    expect(world.impacts.length).toBe(0)
  })

  it('floats only after a lift with both triggers held and settles under the selected gravity on release', () => {
    const floating = new DiceWorld('d6', 1, seeded(3))
    settle(floating)
    expect(floating.gravity).toBe(0.4)
    floating.retune({ gravity: 2 })
    expect(floating.gravity).toBe(0.4)
    floating.retune({ gravity: 0 })
    expect(floating.gravity).toBeCloseTo(0.04)
    floating.retune({ gravity: 0.4 })
    settle(floating)
    floating.advance(1 / 60, [{ ...REST, floatHeld: true }])
    expect(floating.settled).toBe(true)
    expect(floating.gravity).toBeCloseTo(0.16)
    const lift: Drive = { ...REST, accel: new Vector3(0, 0, -2.5), floatHeld: true }
    for (let i = 0; i < 4; i++) floating.advance(1 / 60, [lift])
    expect(floating.gravity).toBe(0)
    // Let the simulated accelerometer return to resting gravity before measuring the drift.
    const still = { ...REST, floatHeld: true }
    for (let i = 0; i < 180; i++) floating.advance(1 / 60, [still])
    floating.impacts.length = 0
    // A slow drift towards a side: it arrives, is felt, and comes back; nothing ever settles.
    const body = floating.bodies[0]
    body.p.set(0, 0, 0.1); body.q.identity(); body.v.set(0.06, 0, 0); body.w.set(0, 0, 0)
    for (let i = 0; i < 180; i++) floating.advance(1 / 60)
    expect(body.v.x).toBeLessThan(-0.01)
    expect(floating.impacts.some(impact => impact.edge && Math.abs(impact.edge.x - BOX.half.x) < 0.001)).toBe(true)
    for (let i = 0; i < 600; i++) floating.advance(1 / 60)
    expect(floating.settled).toBe(false)
    floating.retune({ gravity: 0.6 })
    expect(floating.gravity).toBe(0)
    floating.advance(1 / 60, [REST])
    expect(floating.gravity).toBeCloseTo(0.24)
    expect(floating.thrown).toBe(true)
    expect(settle(floating)).toBeLessThan(20)
  })

  it('can be retuned: a livelier box bounces higher and a slick floor slides further', () => {
    const rebound = (bounce: number) => {
      const world = new DiceWorld('d6', 1, seeded(3))
      world.retune({ bounce })
      const body = world.bodies[0]
      body.q.identity(); body.p.set(0, 0, 0.1); body.v.set(0, 0, 0); body.w.set(0, 0, 0)
      let top = 0, landed = false
      for (let i = 0; i < 240; i++) { world.advance(1 / 240); if (body.v.z > 0.05) landed = true; if (landed) top = Math.max(top, body.p.z) }
      return top
    }
    expect(rebound(0.9)).toBeGreaterThan(rebound(0.3) + 0.03)
    expect(rebound(0)).toBeLessThan(0.012)

    const slide = (friction: number) => {
      const world = new DiceWorld('d6', 1, seeded(3))
      settle(world)
      world.retune({ friction })
      const body = world.bodies[0], from = body.p.clone()
      body.v.set(0.5, 0, 0)
      for (let i = 0; i < 60; i++) world.advance(1 / 240)
      return body.p.distanceTo(from)
    }
    expect(slide(0.02)).toBeGreaterThan(slide(0.9) + 0.02)
    expect(new DiceWorld('d6', 1).tuning).toEqual({ gravity: 1, bounce: 0.42, friction: 0.38 })
  })

  it('preserves the world-space trajectory and orientation while the box moves freely around a floating die', () => {
    const world = new DiceWorld('d6', 1, seeded(6))
    const still: Drive = { ...REST, floatHeld: true }
    world.toss()
    world.advance(1 / 120, [still])
    expect(world.gravity).toBe(0)
    const body = world.bodies[0]
    body.p.set(0, 0, 0.1); body.v.set(0.02, 0.01, 0); body.w.set(0, 0, 0)
    const start = body.p.clone()
    const attitude = body.q.clone()
    world.impacts.length = 0

    const gyro = new Vector3(1.1, -0.6, 2)
    for (const ax of [0.8, -0.8]) {
      for (let i = 0; i < 6; i++) {
        world.advance(0.01, [{ ...still, accel: new Vector3(ax, 0, 1), gyro }])
      }
    }
    const seen = body.p.clone().applyQuaternion(world.box.rotation).add(world.box.offset)
    const seenAttitude = world.box.rotation.clone().multiply(body.q)
    expect(world.box.offset.x).toBeGreaterThan(0.016)
    expect(world.box.turn.length()).toBeGreaterThan(0.1)
    expect(seen.distanceTo(start.add(new Vector3(0.02, 0.01, 0).multiplyScalar(0.12)))).toBeLessThan(1e-8)
    expect(seenAttitude.angleTo(attitude)).toBeLessThan(1e-6)
    expect(world.impacts).toHaveLength(0)
  })

  it('transfers momentum from the moving wall only once it reaches a floating die', () => {
    const world = new DiceWorld('d6', 1, seeded(6))
    const still: Drive = { ...REST, floatHeld: true }
    world.toss()
    world.advance(1 / 120, [still])
    const body = world.bodies[0]
    body.p.set(-0.04, 0, 0.1); body.q.identity(); body.v.set(0, 0, 0); body.w.set(0, 0, 0)
    world.impacts.length = 0
    const push: Drive = { ...still, accel: new Vector3(1, 0, 1) }
    world.advance(0.025, [push])
    expect(body.v.length()).toBeLessThan(1e-8)
    expect(world.impacts).toHaveLength(0)

    for (let i = 0; i < 15 && !world.impacts.length; i++) world.advance(0.01, [push])
    expect(world.impacts.some(impact => impact.edge && impact.edge.x < 0)).toBe(true)
    expect(body.v.x).toBeGreaterThan(0.05)
    expect(inside(world)).toBe(true)
  })

  it('keeps a die pushed into a corner inside the corner\'s curve', () => {
    const world = new DiceWorld('d6', 1, seeded(9))
    settle(world)
    // The box tipped 50° towards its far right corner. Allow 0.2 mm for contact correction between substeps.
    const tip = { accel: new Vector3(-0.54, -0.54, 0.64), gyro: new Vector3() }
    for (let i = 0; i < 180; i++) { world.advance(1 / 60, [tip]); expect(inside(world, 2e-4)).toBe(true) }
    const body = world.bodies[0]
    expect(body.p.x).toBeGreaterThan(BOX.half.x - 0.03); expect(body.p.y).toBeGreaterThan(BOX.half.y - 0.03)
    // Not into the square corner the curve cuts off.
    const nearest = Math.max(...body.world.map(v => Math.hypot(Math.max(0, v.x - (BOX.half.x - BOX.corner)), Math.max(0, v.y - (BOX.half.y - BOX.corner)))))
    expect(nearest).toBeGreaterThan(BOX.corner - 0.002); expect(nearest).toBeLessThanOrEqual(BOX.corner + 1e-4)
  })

  it('reports rolling along the floor, and none in the air or at rest', () => {
    const world = new DiceWorld('d6', 1, seeded(12))
    settle(world)
    world.rolling.speed = 0
    world.advance(1 / 60)
    expect(world.rolling.speed).toBe(0)
    world.toss(); world.bodies[0].v.set(0.6, 0, 0); world.bodies[0].w.set(0, 30, 0)
    world.advance(1 / 60)
    expect(world.rolling.speed).toBeGreaterThan(0.2)
    const body = world.bodies[0]
    body.p.set(0, 0, 0.12); body.v.set(0.1, 0, 0); world.rolling.speed = 0
    world.advance(1 / 60)
    expect(world.rolling.speed).toBe(0)
  })

  it('counts a throw only when something leaves the floor or turns over, not when the box is nudged', () => {
    const world = new DiceWorld('d6', 2, seeded(21))
    expect(world.thrown).toBe(true)                       // dropped in
    settle(world)
    const before = world.results()
    // A button pressed, a motor buzzing: a quarter of a g sideways for a moment. It wakes, slides a hair, settles.
    for (let i = 0; i < 4; i++) world.advance(1 / 60, [{ accel: new Vector3(0.25, 0.1, 1), gyro: new Vector3(0, 0, 1) }])
    expect(world.settled).toBe(false)
    for (let i = 0; i < 90 && !world.settled; i++) world.advance(1 / 60, [{ accel: new Vector3(0, 0, 1), gyro: new Vector3() }])
    expect(world.settled).toBe(true); expect(world.thrown).toBe(false); expect(world.results()).toEqual(before)
    // A real shake.
    for (let i = 0; i < 4; i++) world.advance(1 / 60, [{ accel: new Vector3(0.6, 0, -2.5), gyro: new Vector3() }])
    for (let i = 0; i < 10; i++) world.advance(1 / 60, [{ accel: new Vector3(0, 0, 1), gyro: new Vector3() }])
    expect(world.thrown).toBe(true)
    settle(world)
    expect(world.thrown).toBe(true)
    world.toss(); expect(world.thrown).toBe(true)
  })

  it('has a finger that pushes a die along, flicks it with a quick stroke, and is not itself pushed', () => {
    const still = (world: DiceWorld) => { settle(world); const body = world.bodies[0]; body.q.identity(); body.p.set(0, 0, 0.008); body.v.set(0, 0, 0); body.w.set(0, 0, 0); return body }
    // A slow push: the finger comes down to the left of the die and moves right through where it lies.
    const pushed = new DiceWorld('d6', 1, seeded(31)), slow = still(pushed)
    pushed.touch({ x: -0.03, y: 0 })
    for (let i = 0; i <= 60; i++) { pushed.touch({ x: -0.03 + 0.04 * i / 60, y: 0 }); pushed.advance(1 / 60) }
    expect(pushed.finger!.p.x).toBeCloseTo(0.01, 2)                       // it went where it was sent
    expect(slow.p.x).toBeGreaterThan(0.01 + 0.006 + 0.007)                // the die is ahead of it, not run through
    expect(slow.p.x).toBeLessThan(0.05)
    expect(pushed.thrown).toBe(false)                                     // slid, not thrown: no new reading
    // A flick: the same stroke in a twentieth of a second sends it across the box.
    const flicked = new DiceWorld('d6', 1, seeded(31)), fast = still(flicked)
    flicked.touch({ x: -0.03, y: 0 })
    for (let i = 0; i <= 3; i++) { flicked.touch({ x: -0.03 + 0.04 * i / 3, y: 0 }); flicked.advance(1 / 60) }
    flicked.touch(null); expect(flicked.finger).toBeNull()
    let farthest = 0, fastest = 0
    for (let i = 0; i < 30; i++) { flicked.advance(1 / 60); farthest = Math.max(farthest, fast.p.x); fastest = Math.max(fastest, fast.v.length()) }
    expect(farthest).toBeGreaterThan(0.045); expect(fastest).toBeGreaterThan(0.3)
    expect(inside(flicked)).toBe(true)
    // A finger down beside a settled die wakes it; one far away does not.
    const asleep = new DiceWorld('d6', 1, seeded(31)), lying = still(asleep)
    settle(asleep)
    asleep.touch({ x: lying.p.x + 0.05, y: lying.p.y > 0 ? -0.03 : 0.03 }); expect(asleep.settled).toBe(true)
    asleep.touch({ x: lying.p.x + 0.012, y: lying.p.y }); expect(asleep.settled).toBe(false)
  })

  it('caps the number of bodies', () => {
    expect(new DiceWorld('d6', 99).bodies.length).toBe(MAX_BODIES)
  })

  it('wakes a settled box when the controller is shaken, and throws the die', () => {
    const world = new DiceWorld('d6', 1, seeded(2))
    settle(world)
    const rest = world.bodies[0].p.clone()
    world.advance(1 / 60, [{ accel: new Vector3(0, 0, 1.01), gyro: new Vector3() }])
    expect(world.settled).toBe(true)
    // A sharp downward jerk of the box: 3 g for 50 ms leaves the die in the air.
    for (let i = 0; i < 3; i++) world.advance(1 / 60, [{ accel: new Vector3(0.5, 0, -3), gyro: new Vector3() }])
    expect(world.settled).toBe(false)
    expect(world.bodies[0].p.z).toBeGreaterThan(rest.z + 0.005)
    world.impacts.length = 0
    for (let i = 0; i < 30; i++) world.advance(1 / 60, [{ accel: new Vector3(0, 0, 1), gyro: new Vector3() }])
    expect(world.impacts.some(impact => impact.kind === 'wall' && impact.strength > 0.1)).toBe(true)
  })

  it('slides a die down a tilted box', () => {
    const world = new DiceWorld('d6', 1, seeded(4))
    settle(world)
    const tilt = { accel: new Vector3(0, Math.sin(1), Math.cos(1)), gyro: new Vector3() }   // top edge raised 57°
    for (let i = 0; i < 120; i++) world.advance(1 / 60, [tilt])
    expect(world.bodies[0].p.y).toBeLessThan(-BOX.half.y + 0.02)
  })

  it('lands every face of a d6 and both sides of a coin', () => {
    const random = seeded(99)
    for (const [kind, throws] of [['d6', 90], ['coin', 40]] as const) {
      const world = new DiceWorld(kind, 1, random), seen = new Map<number, number>()
      for (let i = 0; i < throws; i++) {
        world.toss(); settle(world)
        const value = world.results()[0]
        seen.set(value, (seen.get(value) ?? 0) + 1)
      }
      const faces = kind === 'coin' ? 2 : 6
      for (let value = 1; value <= faces; value++) expect(seen.get(value) ?? 0, `${kind} ${value}`).toBeGreaterThan(throws / faces / 4)
    }
  }, 60_000)
})
