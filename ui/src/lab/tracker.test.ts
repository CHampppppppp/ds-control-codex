import { describe, expect, it } from 'vitest'
import type { LabRow } from '../contracts/lab'
import { defaultSettings, Tracker } from './tracker'

const HZ = 1000
/** Flat on a desk (the reading points out of the face), plus `push` g along x for each sample index. */
function run(tracker: Tracker, seconds: number, push: (t: number) => number = () => 0, start = 0, axis = 0, observe?: (x: number) => void) {
  let last = null
  for (let i = 0; i < seconds * HZ; i++) {
    const t = start + i / HZ, row: LabRow = [t, 0.001, -0.002, 0.0005, 0, 0, 1, 0, 0, 0, 0, 0]
    row[4 + axis] += push(t - start)
    last = tracker.step(row) ?? last
    if (last) observe?.(last.position.x)
  }
  return last
}

describe('Tracker', () => {
  it('calibrates after holding still, then stays at the origin', () => {
    const tracker = new Tracker({ ...defaultSettings, mode: 'inertial' })
    expect(run(tracker, 0.3)).toBeNull()
    expect(tracker.calibrating).toBe(true)
    run(tracker, 0.5, undefined, 0.3)
    expect(tracker.calibrating).toBe(false)
    const still = run(tracker, 2, undefined, 0.8)!
    expect(still.position.length()).toBeLessThan(1e-3)
    expect(tracker.rate).toBeCloseTo(HZ, -1)
  })
  it('a push to the right and a stop moves the pen right, and it stays there', () => {
    const tracker = new Tracker({ ...defaultSettings, mode: 'inertial' })
    run(tracker, 0.8)
    let furthest = 0, backtrack = 0
    const moved = run(tracker, 1, t => (t < 0.2 ? 0.2 : t < 0.4 ? -0.2 : 0), 0.8, 0, x => {
      furthest = Math.max(furthest, x)
      backtrack = Math.max(backtrack, furthest - x)
    })!
    expect(backtrack).toBeLessThan(0.002)
    expect(moved.position.x).toBeCloseTo(0.31, 1)
    expect(Math.abs(moved.position.y)).toBeLessThan(0.02)
    expect(Math.abs(moved.position.z)).toBeLessThan(0.02)
    const later = run(tracker, 1, undefined, 1.8)!
    expect(later.position.distanceTo(moved.position)).toBeLessThan(0.02)
  })
  it('inertial mode moves in depth and height from physical translation alone', () => {
    const push = (t: number) => (t < 0.2 ? 0.2 : t < 0.4 ? -0.2 : 0)
    const tracker = new Tracker({ ...defaultSettings, mode: 'inertial' })
    run(tracker, 0.8)
    expect(run(tracker, 1, push, 0.8, 1)!.position.z).toBeLessThan(-0.05)
    tracker.recentre()
    expect(run(tracker, 1, push, 1.8, 2)!.position.y).toBeGreaterThan(0.05)
  })
  it('pointer mode starts at the origin', () => {
    const tracker = new Tracker()
    expect(run(tracker, 1)!.position.length()).toBeLessThan(1e-6)
  })
  it('preserves velocity through a coast and reverses direction during a held stroke', () => {
    const tracker = new Tracker({ ...defaultSettings, mode: 'inertial' })
    run(tracker, 0.8)
    const sample = (t: number, a: number) =>
      tracker.step([t, 0.001, -0.002, 0.0005, a / 9.80665, 0, 1, 0.5, 0, 0, 0, 0])!
    let beforeReverse = 0, end = 0
    for (let i = 0; i < 1600; i++) {
      const t = i / HZ
      const a = t < 0.2 ? 1 : t < 0.6 ? 0 : t < 1 ? -1 : t < 1.4 ? 0 : 1
      const step = sample(0.8 + t, a)
      if (i === 599) {
        beforeReverse = step.position.x
        expect(tracker.speed).toBeCloseTo(0.2, 2)
      }
      end = step.position.x
    }
    expect(beforeReverse).toBeGreaterThan(0.35)
    expect(end).toBeCloseTo(0, 2)
  })

  it('integrates a smooth closed loop without zeroing low-speed portions', () => {
    const tracker = new Tracker({ ...defaultSettings, mode: 'inertial' })
    run(tracker, 0.8)
    const duration = 3, radius = 0.12
    let end = null
    for (let i = 0; i <= duration * HZ; i++) {
      const t = i / HZ, progress = t / duration
      // Circle with a smooth speed profile, starting and ending at rest.
      const angle = 2 * Math.PI * (3 * progress ** 2 - 2 * progress ** 3)
      const speed = 2 * Math.PI * (6 * progress - 6 * progress ** 2) / duration
      const acceleration = 2 * Math.PI * (6 - 12 * progress) / duration ** 2
      const ax = -radius * (Math.cos(angle) * speed ** 2 + Math.sin(angle) * acceleration)
      const ay = radius * (-Math.sin(angle) * speed ** 2 + Math.cos(angle) * acceleration)
      end = tracker.step([0.8 + t, 0.001, -0.002, 0.0005, ax / 9.80665, 0, 1 + ay / 9.80665, 0.5, 0, 0, 0, 0])
    }
    expect(end!.position.length()).toBeLessThan(0.015)
  })

})
