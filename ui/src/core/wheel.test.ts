import { describe, expect, it } from 'vitest'
import { allWheelSlots, pickSlot, slotAngleIn, slotLayout, slotPan, slotPosition, wheelSlots, type WheelSlot } from './wheel'

const all = new Set<WheelSlot>(wheelSlots)
const at = (degrees: number, length = 1) => ({ x: Math.cos(degrees * Math.PI / 180) * length, y: Math.sin(degrees * Math.PI / 180) * length })

describe('skill wheel geometry', () => {
  it('has a slot straight up and straight down, and the rest on the diagonals', () => {
    expect(slotPosition('up', 100)).toEqual({ x: expect.closeTo(0), y: expect.closeTo(-100) })
    expect(slotPosition('down', 100)).toEqual({ x: expect.closeTo(0), y: expect.closeTo(100) })
    expect(slotPosition('upRight', 100)).toEqual({ x: expect.closeTo(86.6, 1), y: expect.closeTo(-50) })
    expect(slotPosition('downLeft', 100)).toEqual({ x: expect.closeTo(-86.6, 1), y: expect.closeTo(50) })
  })

  it.each([
    [90, 'up'], [60.1, 'up'], [59.9, 'upRight'], [0.1, 'upRight'], [-0.1, 'downRight'], [-90, 'down'],
    [-120.1, 'downLeft'], [180.1, 'downLeft'], [179.9, 'upLeft'], [120.1, 'upLeft'],
  ] as const)('points at %s° → %s', (degrees, slot) => {
    expect(pickSlot(at(degrees), null, all)).toBe(slot)
  })

  it('picks nothing near the centre, keeps the slot between the thresholds, and skips empty slots', () => {
    expect(pickSlot(at(90, 0.29), 'up', all)).toBeNull()
    expect(pickSlot(at(30, 0.4), 'up', all)).toBe('up')
    expect(pickSlot(at(30, 0.4), null, all)).toBeNull()
    expect(pickSlot(at(90), null, new Set(['down']))).toBeNull()
  })
})

describe('CFG-WHEEL: 4, 6 or 8 places', () => {
  it('lays out a cross, the honeycomb and every 45°', () => {
    expect(slotLayout(4)).toEqual(['up', 'right', 'down', 'left'])
    expect(slotLayout(6)).toEqual(wheelSlots)
    expect(slotLayout(8)).toHaveLength(8)
    expect(slotAngleIn('upRight', 6)).toBe(30); expect(slotAngleIn('upRight', 8)).toBe(45)
    expect(slotPosition('right', 100, 4)).toEqual({ x: expect.closeTo(100), y: expect.closeTo(0) })
  })

  it.each([
    [4, 46, 'up'], [4, 44, 'right'], [4, -170, 'left'],
    [8, 68, 'up'], [8, 67, 'upRight'], [8, 22, 'right'], [8, -100, 'down'], [8, 150, 'upLeft'], [8, 170, 'left'],
  ] as const)('a wheel of %i at %s° → %s', (count, degrees, slot) => {
    expect(pickSlot(at(degrees), null, new Set(allWheelSlots), count)).toBe(slot)
  })

  it('takes its own thresholds, and pans like the app', () => {
    expect(pickSlot(at(90, 0.55), null, all, 6, { pickAt: 0.6, noneUnder: 0.2 })).toBeNull()
    expect(pickSlot(at(90, 0.25), 'up', all, 6, { pickAt: 0.6, noneUnder: 0.2 })).toBe('up')
    expect(slotPan('upRight', 6)).toBe(0.87); expect(slotPan('upRight', 8)).toBe(0.71); expect(slotPan('left', 4)).toBe(-1)
  })
})
