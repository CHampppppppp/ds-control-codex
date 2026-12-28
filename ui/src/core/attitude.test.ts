import { describe, expect, it } from 'vitest'
import { fuseAttitude, restingAttitude } from './attitude'

const settle = (gravity: number[], rotation = [0, 0, 0], seconds = 1 / 30, from = restingAttitude) => {
  let attitude = from
  for (let i = 0; i < 60; i++) attitude = fuseAttitude(attitude, { gravity, rotation }, seconds)
  return attitude
}
describe('controller attitude from motion sensors', () => {
  it('reads a relaxed grip as neutral and tilts from gravity without drift', () => {
    const grip = settle([0, -Math.sin(0.6), -Math.cos(0.6)])
    expect(Math.abs(grip.pitch)).toBeLessThan(0.01); expect(Math.abs(grip.roll)).toBeLessThan(0.01)
    expect(settle([0, 0, -1]).pitch).toBeCloseTo(-0.6, 2)
    expect(settle([0, -1, 0]).pitch).toBeCloseTo(Math.PI / 2 - 0.6, 2)
    expect(settle([0.5, 0, -0.866]).roll).toBeCloseTo(Math.PI / 6, 2)
    expect(settle([-0.5, 0, -0.866]).roll).toBeCloseTo(-Math.PI / 6, 2)
  })
  it('shows a turn from the gyro, then eases back to centre', () => {
    const turned = settle([0, 0, -1], [0, 0, 1.5], 1 / 30)
    expect(turned.yaw).toBeGreaterThan(0.4); expect(turned.yaw).toBeLessThanOrEqual(1.2)
    let rest = turned
    for (let i = 0; i < 600; i++) rest = fuseAttitude(rest, { gravity: [0, 0, -1], rotation: [0, 0, 0] }, 1 / 30)
    expect(Math.abs(rest.yaw)).toBeLessThan(0.01)
  })
  it('holds still under accelerometer noise but follows a deliberate tilt at once', () => {
    let attitude = settle([0, -Math.sin(0.6), -Math.cos(0.6)]), low = Infinity, high = -Infinity
    for (let i = 0; i < 300; i++) {
      // ±0.04 g of tremor and rumble with the gyro at its idle noise floor.
      const wobble = 0.04 * Math.sin(i * 2.3)
      attitude = fuseAttitude(attitude, { gravity: [wobble, -Math.sin(0.6) - wobble, -Math.cos(0.6) + wobble], rotation: [0.01, -0.02, 0.01] }, 1 / 30)
      low = Math.min(low, attitude.pitch, attitude.roll); high = Math.max(high, attitude.pitch, attitude.roll)
      expect(attitude.yaw).toBe(0)
    }
    // Raw readings swing by about ±0.05 rad; the model may show at most a tenth of that.
    expect(high - low).toBeLessThan(0.012)
    for (let i = 0; i < 6; i++) attitude = fuseAttitude(attitude, { gravity: [0.5, 0, -0.866], rotation: [0, 2, 0] }, 1 / 30)
    expect(attitude.roll).toBeGreaterThan(0.8 * (Math.PI / 6))
  })
  it('discounts readings taken while the hand is accelerating the controller', () => {
    const still = settle([0, 0, -1])
    const jolt = fuseAttitude(still, { gravity: [1.5, 0, -1], rotation: [0, 0, 0] }, 1 / 30)
    expect(Math.abs(jolt.roll)).toBeLessThan(0.02)
  })
  it('ignores free fall, missing samples and implausible time steps', () => {
    const before = { pitch: 0.2, roll: -0.1, yaw: 0.3 }
    expect(fuseAttitude(before, { gravity: [0, 0, 0], rotation: [0, 0, 9] }, 1 / 30)).toBe(before)
    expect(fuseAttitude(before, { gravity: [0, 0, -1], rotation: [0, 0, 9] }, 30).yaw).toBe(0.3)
    expect(fuseAttitude(before, { gravity: [0, 0, -1], rotation: [0, 0, NaN] }, 1 / 30).yaw).toBeLessThanOrEqual(0.3)
  })
})
