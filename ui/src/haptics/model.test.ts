import { describe, expect, it } from 'vitest'
import type { Envelope } from '../contracts/haptics'
import { addPoint, seconds } from './model'

const wood: Envelope = { amp: [{ t: 0, v: 0 }, { t: 0.005, v: 1 }, { t: 0.2, v: 0 }], freq: [{ t: 0, hz: 190 }] }

describe('addPoint', () => {
  it('puts a new last pitch point inside the strength, where it is heard', () => {
    const [next, at] = addPoint(wood, 'freq', 0)!
    expect(at).toBe(1)
    expect(next.freq[1].t).toBeGreaterThan(0)
    expect(next.freq[1].t).toBeLessThanOrEqual(seconds(wood))
  })
})
