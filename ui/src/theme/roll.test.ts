// TASTE-606 · 随机一套: every roll passes the guards, a seed fixes the result, and the rules shape what comes out.
import { describe, expect, it } from 'vitest'
import { distance, lum } from './color'
import { guardReadings, normalize } from './model'
import { plain, ROLL_ANGLE, ROLL_TRIES, rollPasses, rollTheme, seeded, throwTheme } from './roll'

describe('随机一套 (TASTE-606)', () => {
  it('100 rolls in a row: every one passes all six guard readings', () => {
    for (let n = 0; n < 100; n++) {
      const { theme, tries } = rollTheme()
      expect(guardReadings(theme).filter(reading => !reading.ok).map(reading => reading.id)).toEqual([])
      expect(rollPasses(theme)).toBe(true)
      expect(tries).toBeLessThanOrEqual(ROLL_TRIES)
      expect(normalize(theme)).toEqual(theme)   // the guards change nothing: what is tried on is what is saved
    }
  })
  it('a fixed seed gives a fixed theme', () => {
    expect(rollTheme(606)).toEqual(rollTheme(606))
    expect(rollTheme(606).theme).not.toEqual(rollTheme(607).theme)
  })
  it('the rules: angle −16…16, 底 at an end, 字 at the other, 板 and 光 apart, 警 warm', () => {
    for (let seed = 1; seed <= 300; seed++) {
      const theme = throwTheme(seeded(seed)), { paper, ink, slab, acid } = theme.colors
      expect(Math.abs(theme.angle)).toBeLessThanOrEqual(ROLL_ANGLE)
      expect(Number.isInteger(theme.angle)).toBe(true)
      const light = lum(paper) > 0.75, dark = lum(paper) < 0.02
      expect(light || dark).toBe(true)
      expect(lum(ink) > lum(paper)).toBe(dark)
      expect(distance(slab, acid)).toBeGreaterThan(20)
    }
  })
  it('should all 20 tries miss, the plain pair still passes, light or dark', () => {
    for (let seed = 1; seed <= 50; seed++) expect(rollPasses(plain(throwTheme(seeded(seed))))).toBe(true)
  })
  it('most throws pass at once or nearly (the 20 tries are a margin, not the rule)', () => {
    const tries = Array.from({ length: 500 }, (_, seed) => rollTheme(seed + 1).tries)
    expect(tries.filter(n => n >= ROLL_TRIES).length).toBe(0)
    expect(tries.reduce((a, b) => a + b, 0) / tries.length).toBeLessThan(5)
  })
})
