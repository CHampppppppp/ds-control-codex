import { describe, expect, it } from 'vitest'
import { lean } from '../theme'
import { BARS, windowLayout } from './windowLayout'

// design.md §3.11 「算出来的数」（晴空，右倾 12°）.
const table = {
  '960x640': { P: 516, g: 26, S: 960, X0: 0, narrowTabs: true, hideName: true, showNumeral: false, padW: 328, slabW: 408, labelRoom: 183, D: 402, slot: 88, sideW: 322, listW: 414, panelW: 300, art: 168, drawer: 523 },
  '1180x808': { P: 684, g: 32, S: 1180, X0: 0, narrowTabs: false, hideName: false, showNumeral: true, numeral: 192, padW: 519, slabW: 599, labelRoom: 191, D: 496, slot: 92, sideW: 418, listW: 531, panelW: 356, art: 168, drawer: 590 },
  '1440x900': { P: 776, g: 39, S: 1440, X0: 0, narrowTabs: false, hideName: false, showNumeral: true, numeral: 217, padW: 590, slabW: 670, labelRoom: 278, D: 560, slot: 92, sideW: 560, listW: 560, panelW: 400, art: 168, drawer: 640 },
  '1920x1080': { P: 956, g: 48, S: 1440, X0: 240, narrowTabs: false, hideName: false, showNumeral: true, numeral: 240, padW: 634, slabW: 714, labelRoom: 487, D: 560, slot: 92, sideW: 553, listW: 560, panelW: 400, art: 168, drawer: 640 },
}

describe('window sizes (design.md §3.11)', () => {
  it('gives the table\'s numbers at the four standard sizes', () => {
    for (const [size, want] of Object.entries(table)) {
      const [W, H] = size.split('x').map(Number), L = windowLayout(W, H - BARS.top - BARS.bottom, lean(12))
      const got = { P: L.P, g: L.g, S: L.S, X0: L.X0, narrowTabs: L.narrowTabs, hideName: L.hideName, showNumeral: L.showNumeral, numeral: L.numeral,
        padW: L.keys.padW, slabW: L.keys.slabW, labelRoom: L.keys.labelRoom, D: L.wheel.D, slot: L.wheel.slot, sideW: Math.round(L.wheel.sideW),
        listW: L.settings.listW, panelW: Math.round(L.settings.panelW), art: L.settings.art, drawer: L.drawer.width }
      expect(got, size).toMatchObject(want)
    }
  })

  it('changes a pixel at a time while the window is dragged: no jumps', () => {
    const k = lean(12)
    for (let W = 960; W < 2000; W++) {
      const a = windowLayout(W, 600, k), b = windowLayout(W + 1, 600, k)
      for (const [x, y] of [[a.keys.slab.l!, b.keys.slab.l!], [a.keys.slab.r!, b.keys.slab.r!], [a.wheel.slab.r!, b.wheel.slab.r!], [a.settings.slab.l!, b.settings.slab.l!]])
        expect(Math.abs(y - x), `W ${W}`).toBeLessThanOrEqual(3)
    }
    for (let P = 516; P < 1000; P++) {
      const a = windowLayout(1180, P, k), b = windowLayout(1180, P + 1, k)
      expect(Math.abs(b.keys.slab.at - a.keys.slab.at), `P ${P}`).toBeLessThanOrEqual(3)
      expect(Math.abs(b.wheel.slab.at - a.wheel.slab.at), `P ${P}`).toBeLessThanOrEqual(3)
    }
  })

  it('still holds a composition in the tightest case: 960 × 640 at ±20°', () => {
    for (const angle of [-20, 20]) {
      const L = windowLayout(960, 516, lean(angle))
      expect(L.keys.padW).toBeGreaterThanOrEqual(300)
      expect(L.keys.labelRoom).toBeGreaterThan(140)
      expect(L.wheel.sideW).toBeGreaterThan(280)
      expect(L.settings.panelW).toBeGreaterThan(200)
      expect(L.settings.panelLeft + L.settings.panelW).toBeLessThanOrEqual(960)
      expect(L.wheel.sideLeft + L.wheel.sideW).toBeLessThanOrEqual(960)
    }
  })

  it('centres the stage past 1440 and runs nothing wider', () => {
    const L = windowLayout(2560, 1316, lean(12))
    expect(L.S).toBe(1440); expect(L.X0).toBe(560)
    expect(L.wheel.left).toBe(560 + 48 + 28)
    expect(L.settings.panelLeft + L.settings.panelW).toBeLessThanOrEqual(2560 - 560)
  })

  it('ST-01: the four STAGE prototypes fit every window from the smallest, at any lean, and change a pixel at a time', () => {
    for (const angle of [-20, 0, 20]) {
      const k = lean(angle)
      let before = windowLayout(960, 516, k).prototypes
      for (let W = 960; W <= 2000; W++) {
        const now = windowLayout(W, 516, k).prototypes
        expect(now.board && now.reading && now.timetable, `${W} ${angle}°`).toBeTruthy()
        expect(Math.abs(now.timetable!.at - before.timetable!.at), `${W} ${angle}°`).toBeLessThanOrEqual(3)
        expect(Math.abs(now.reading!.list - before.reading!.list), `${W} ${angle}°`).toBeLessThanOrEqual(3)
        expect(Math.abs(now.board!.width - before.board!.width), `${W} ${angle}°`).toBeLessThanOrEqual(3)
        before = now
      }
    }
  })
  it('ST-01: leaves the old numbers alone (the prototypes are an addition)', () => {
    const L = windowLayout(1180, 684, lean(12))
    expect(Object.keys(L)).toEqual(['W', 'P', 'g', 'S', 'X0', 'narrowTabs', 'hideName', 'numeral', 'showNumeral', 'keys', 'wheel', 'settings', 'drawer', 'prototypes'])
  })
})
