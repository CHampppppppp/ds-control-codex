import { describe, expect, it } from 'vitest'
import { gesture, hold, leave, leaveFor, lit, type Mood } from './moods'

const moods: Mood[] = ['', 'listening', 'thinking', 'writing', 'acting', 'done', 'failed']

describe('AIDA moods', () => {
  it('a gesture begins and ends at nothing, and no pose leaves the room the window has', () => {
    for (const mood of moods) {
      for (const at of [0, 2, Infinity]) for (const value of Object.values(gesture(mood, at))) expect(value).toBeCloseTo(0, 6)
      for (let s = 0; s < 20; s += 0.02) { const y = hold(mood, s).y + gesture(mood, s).y; expect(y).toBeGreaterThan(-22); expect(y).toBeLessThan(12) }
    }
  })
  it('the way out starts from the pose it is in and ends head down, upright and still', () => {
    const from = hold('listening', 3), end = leave(leaveFor, from)
    expect(leave(0, from)).toEqual(from)
    expect(end.pitch / Math.PI).toBeCloseTo(5, 6); for (const axis of ['roll', 'yaw', 'y'] as const) expect(end[axis]).toBeCloseTo(0, 6)
  })
  it('the gap wears the light and glows as bright as it is; a dark lamp does not glow', () => {
    expect(lit('#ff0000')).toEqual({ bar: '#ff0000', hue: '#ff0000', strength: 1 })
    expect(lit('#000000')).toEqual({ bar: '#10204a', hue: '#000000', strength: 0 })
  })
})
