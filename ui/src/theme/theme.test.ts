// TASTE-101: the theme model against the mock, the one shape, the angle range and the guards of design.md §3.9.
import { describe, expect, it } from 'vitest'
import { join } from 'node:path'
import { read, repo } from '../rules/scan'
import {
  ALERT_FLOOR, ANGLE_MAX, ANGLE_MIN, contrast, defaultPreset, distance, derive, holdAlert, lean, normalize, presetById, presets,
  READABLE, readShape, reads, shapes, slantX, textOnBlocks, textures, type Theme,
} from '.'
import { tables } from '../i18n'

// ── The mock's own code, run as is ──
// Pull the colour helpers, lean() and the variable table of apply() out of mock.html, so the test fails if either side drifts.
const mock = read(join(repo, 'docs/design-mock.html'))
const between = (start: string, end: string) => {
  const from = mock.indexOf(start), to = mock.indexOf(end, from)
  if (from < 0 || to < 0) throw new Error(`mock.html no longer has ${start} … ${end}`)
  return mock.slice(from, to)
}
const mockThemes = between('const themes = {', 'const shapeNames')
const mockColor = between('const rgb = ', '// 斜度和形')
const mockLean = between('function lean() {', '// 每一页的板')
const mockVars = between('const { paper, ink, slab, acid, alert } = state.colors', '  for (const [name, value] of Object.entries(vars))')
// eslint-disable-next-line @typescript-eslint/no-implied-eval
const runMock = new Function('state', `${mockColor}\n${mockLean}\n${mockVars}\nreturn { vars, lean: lean(), dark, outside: dark ? '#000000' : mix(paper, ink, 0.12),
  ink2: mix(paper, ink, 0.64), ink3: mix(paper, ink, 0.4) }`) as (state: Theme) => {
  vars: Record<string, string>; lean: { l: number; r: number; cut: number[] }; dark: boolean; outside: string; ink2: string; ink3: string
}
// eslint-disable-next-line @typescript-eslint/no-implied-eval
const mockPresets = new Function(`${mockThemes.replace('const themes = ', 'return ')}`)() as Record<string, Theme>

/** derive() under the mock's variable names. */
const asMockVars = (theme: Theme) => {
  const d = derive(theme)
  return {
    paper: d.paper, ink: d.ink, slab: d.slab, acid: d.acid, alert: d.alert, 'slab-base': d.slabBase, 'on-slab': d.onSlab, 'on-alert': d.onAlert,
    'slab-fill': d.slabFill, 'slab-tint': d.slabTint, 'on-plate': d.onPlate, 'on-acid': d.onAcid, bar: d.bar, 'on-bar': d.onBar,
    wire: d.wire, 'shell-line': d.shellLine, 'slot-bg': d.slotBg, 'slot-fg': d.slotFg, 'slot-line': d.slotLine,
    'art-hi': d.artHi, 'dial-zone': d.dialZone, 'dial-dot': d.dialDot,
  }
}

const sky = defaultPreset.theme

describe('the theme model (design.md §3.9)', () => {
  it('has the seven presets of the mock, 晴空 first, each with a name in the dictionary', () => {
    expect(presets.map(p => p.id)).toEqual(['clearSky', 'nightFlight', 'acidRain', 'redLine', 'concrete', 'fogCoast', 'grid'])
    expect(presets.map(p => tables['zh-Hans'][p.name])).toEqual(Object.keys(mockPresets))
    presets.forEach((p, i) => expect(p.theme).toEqual(Object.values(mockPresets)[i]))
    expect(Object.isFrozen(sky) && Object.isFrozen(sky.colors)).toBe(true)
    expect(presetById('grid')?.theme.tex).toBe('glow')
  })

  it('derives 晴空 exactly as mock.html does, value by value', () => {
    const want = runMock(structuredClone(sky))
    expect(asMockVars(sky)).toEqual(want.vars)
    const d = derive(sky)
    expect(d.dark).toBe(want.dark)
    expect(d.outside).toBe(want.outside)
    // ST-16G (F-21): 字三 is no longer the mock's fixed 40%: 2.6:1 there. Its own test is below.
    expect(d.ink2).toBe(want.ink2)
    expect(d.lean.l).toBeCloseTo(want.lean.l, 12)
    expect(d.lean.r).toBeCloseTo(want.lean.r, 12)
    d.lean.cut.forEach((cut, i) => expect(cut).toBeCloseTo(want.lean.cut[i], 12))
  })

  it('spells 晴空 out, so a change to it is visible in review', () => {
    expect(asMockVars(sky)).toEqual({
      paper: '#ffffff', ink: '#0b1026', slab: '#0062f2', acid: '#d4ff2a', alert: '#ff4b26',
      'slab-base': '#0062f2', 'on-slab': '#ffffff', 'on-alert': '#0b1026', 'slab-fill': '#0062f2', 'slab-tint': '#2b7df4',
      'on-plate': '#ffffff', 'on-acid': '#0b1026', bar: '#0b1026', 'on-bar': '#ffffff', wire: '#0b1026', 'shell-line': 'transparent',
      'slot-bg': '#ffffff', 'slot-fg': '#0b1026', 'slot-line': 'transparent', 'art-hi': '#d4ff2a', 'dial-zone': '#d4ff2a', 'dial-dot': '#ffffff',
    })
    expect(derive(sky).lean.cut.map(c => +c.toFixed(4))).toEqual([0.2126, 0, 0.2126, 0])
  })

  it('matches the mock for the other presets too, except where light text on a saturated colour wins', () => {
    for (const p of presets.slice(1)) {
      const want = runMock(structuredClone(p.theme) as Theme).vars, got = asMockVars(p.theme) as Record<string, string>
      const differs = Object.keys(want).filter(key => want[key] !== got[key])
      // REFIT: 红线's red slab takes white text, as the mock draws it (R3-18 A darkened the slab to #e41f28 so white reads
      // 4.64). Only 酸雨 differs: its pink-red 警 takes white too (3.58), where the mock picks the darker text.
      // SHAPE-FIX: a 辉光 slab's base is what the glowing slab shows in its middle (the glow through the glass), not the
      // glass alone as the mock had it: what stands on the slab in its colour matches the slab.
      expect(differs, p.id).toEqual(p.id === 'acidRain' ? ['on-alert', 'dial-dot'] : p.theme.tex === 'glow' ? ['slab-base'] : [])
      if (p.id === 'redLine') {
        expect(contrast(got['on-slab'], got['slab-base'])).toBeGreaterThanOrEqual(READABLE)
        expect(got['on-slab']).toBe('#ffffff')
      }
    }
  })
})

describe('angle → lean and corner cuts', () => {
  const k = (angle: number) => Math.tan(angle * Math.PI / 180)

  it('parallelogram: both edges lean the same way; cuts on the side it leans to', () => {
    expect(lean(20)).toEqual({ l: k(20), r: k(20), cut: [k(20), 0, k(20), 0] })
    expect(lean(-20)).toEqual({ l: k(-20), r: k(-20), cut: [0, k(20), 0, k(20)] })
  })
  it('at zero it is an upright rectangle with no cuts and no signed zeros', () => {
    const out = lean(0)
    expect(out).toEqual({ l: 0, r: 0, cut: [0, 0, 0, 0] })
    for (const v of [out.l, out.r, ...out.cut]) expect(Object.is(v, -0)).toBe(false)
  })
  // REFIT (2026-12-05): the trapezoids are gone. What was saved or shared with one still reads, as a parallelogram.
  it('knows one shape, and reads the two it once had as that one', () => {
    expect(shapes).toEqual(['para'])
    expect(['para', 'trap', 'inv', 'round', undefined].map(readShape)).toEqual(['para', 'para', 'para', null, null])
    expect(normalize({ ...sky, shape: 'trap' as never }).shape).toBe('para')
  })
  it('matches the mock at both ends and zero', () => {
    for (const angle of [ANGLE_MIN, 0, ANGLE_MAX]) {
      const want = runMock({ ...sky, angle }).lean, got = lean(angle)
      expect(got.l).toBeCloseTo(want.l, 12); expect(got.r).toBeCloseTo(want.r, 12)
      got.cut.forEach((cut, i) => expect(cut).toBeCloseTo(want.cut[i], 12))
    }
  })
  it('slants an edge about the pivot height', () => {
    expect(slantX(290, k(12), 290, 290)).toBe(290)
    expect(slantX(290, 0.5, 290, 0)).toBe(435)
    expect(slantX(290, 0.5, 290, 684)).toBe(93)
  })
  it('clamps the angle to ±20 and repairs unknown shape and texture', () => {
    expect(normalize({ ...sky, angle: 45 }).angle).toBe(ANGLE_MAX)
    expect(normalize({ ...sky, angle: -90 }).angle).toBe(ANGLE_MIN)
    expect(normalize({ ...sky, angle: Number.NaN }).angle).toBe(0)
    expect(normalize({ ...sky, shape: 'oval' as never, tex: 'chrome' as never })).toMatchObject({ shape: 'para', tex: 'flat' })
    expect(() => normalize({ ...sky, colors: { ...sky.colors, slab: 'blue' } })).toThrow(/slab/)
    expect(normalize({ ...sky, colors: { ...sky.colors, slab: '#0062F2' } }).colors.slab).toBe('#0062f2')
  })
})

// ── Guards: random themes ──
// A small seeded generator so a failure reproduces.
const random = (seed: number) => () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32 }
const randomThemes = (count: number, seed = 101) => {
  const next = random(seed), colour = () => '#' + Math.floor(next() * 0x1000000).toString(16).padStart(6, '0')
  return Array.from({ length: count }, (): Theme => ({
    shape: 'para', angle: Math.round(next() * 40 - 20), tex: textures[Math.floor(next() * 3)],
    colors: { paper: colour(), ink: colour(), slab: colour(), acid: colour(), alert: colour() },
  }))
}

describe('guards (design.md §3.9)', () => {
  const thousand = randomThemes(1000)

  it('keeps every text on a colour block readable (4.5, or light on a saturated colour at 3.5), across a thousand random themes and the presets', () => {
    const failures = [...thousand, ...presets.map(p => p.theme)].flatMap(theme =>
      textOnBlocks(derive(theme)).filter(([, text, block]) => !reads(text, block)).map(([name]) => `${name} in ${JSON.stringify(theme)}`))
    expect(failures).toEqual([])
  })

  it('also covers the worst cases: mid-grey everywhere, and paper equal to ink', () => {
    for (const grey of ['#777777', '#767676', '#808080']) {
      const theme: Theme = { shape: 'para', angle: 0, tex: 'flat', colors: { paper: grey, ink: grey, slab: grey, acid: grey, alert: grey } }
      for (const tex of textures) for (const [name, text, block] of textOnBlocks(derive({ ...theme, tex })))
        expect(contrast(text, block), `${name} ${grey} ${tex}`).toBeGreaterThanOrEqual(READABLE)
    }
  })

  it('holds 警 at its floor against 底', () => {
    for (const p of presets) expect(contrast(p.theme.colors.alert, p.theme.colors.paper), p.id).toBeGreaterThanOrEqual(ALERT_FLOOR)
    for (const theme of thousand) {
      const { paper, alert } = theme.colors, held = holdAlert(paper, alert), d = derive(theme)
      expect(contrast(d.alert, paper)).toBeGreaterThanOrEqual(ALERT_FLOOR)
      if (contrast(alert, paper) >= ALERT_FLOOR) expect(held).toBe(alert)
      else expect(contrast(held, paper)).toBeLessThan(ALERT_FLOOR + 0.25) // stops at the floor, not past it
    }
  })

  it('ST-16G (F-18, F-21, F-22, F-23): the quiet levels and 警 as words read on their own surface', () => {
    const over = (ground: string, veil: string) => { const m = veil.match(/[\d.]+/g)!.map(Number); return '#' + [0, 1, 2].map(i => Math.round(m[i] * m[3] + parseInt(ground.slice(1 + 2 * i, 3 + 2 * i), 16) * (1 - m[3])).toString(16).padStart(2, '0')).join('') }
    for (const { id, theme } of presets) {
      const d = derive(theme)
      expect(contrast(d.ink3, d.paper), `${id} 字三`).toBeGreaterThanOrEqual(READABLE)
      expect(contrast(d.onBar3, d.barBase), `${id} 黑条上的字三`).toBeGreaterThanOrEqual(READABLE)
      expect(reads(over(d.slabBase, d.onSlab2), d.slabBase), `${id} 板上的次要字`).toBe(true)
    }
    for (const theme of [...thousand, ...presets.map(p => p.theme)]) {
      const d = derive(theme)
      for (const [ink, ground] of [[d.alertInk, d.paper], [d.alertSlab, d.slabBase], [d.alertBar, d.barBase]] as const)
        expect(contrast(ink, ground), JSON.stringify(theme)).toBeGreaterThanOrEqual(READABLE)
    }
  })

  it('moves a too-weak 警 away from 底: darker on a light paper, lighter on a dark one', () => {
    const onWhite = holdAlert('#ffffff', '#ffd0c8'), onBlack = holdAlert('#000000', '#301010')
    expect(contrast(onWhite, '#ffffff')).toBeGreaterThanOrEqual(ALERT_FLOOR)
    expect(contrast(onBlack, '#000000')).toBeGreaterThanOrEqual(ALERT_FLOOR)
    expect(holdAlert('#ffffff', '#ffffff')).not.toBe('#ffffff')
  })

  it('outlines focus when 光 is too close to 底 or the slab (no preset needs it since R3-18 B)', () => {
    const grid = presetById('grid')!.theme
    expect(derive({ ...grid, colors: { ...grid.colors, acid: grid.colors.slab } }).focusLine).not.toBe('transparent')
    expect(derive(sky).focusLine).toBe('transparent')
    expect(derive({ ...sky, colors: { ...sky.colors, acid: '#fefefe' } }).focusLine).not.toBe('transparent')
    expect(derive({ ...sky, colors: { ...sky.colors, acid: '#0a66f0' } }).focusLine).not.toBe('transparent')
    expect(presets.filter(p => derive(p.theme).focusLine !== 'transparent').map(p => p.id)).toEqual([])
    // SHAPE-FIX: a glass slab's base (the glow seen through it) is not where 光 lands; the 12-11 purple 辉光 theme stays clean.
    expect(derive({ ...sky, tex: 'glow', colors: { ...sky.colors, slab: '#5b4cf0', acid: '#c9a7dc' } }).focusLine).toBe('transparent')
    expect(distance('#000000', '#ffffff')).toBeCloseTo(100, 1)
  })

  it('outlines the white controller on a light slab', () => {
    expect(derive({ ...sky, colors: { ...sky.colors, slab: '#f4f4f4' } }).shellLine).toBe(sky.colors.ink)
    expect(derive(sky).shellLine).toBe('transparent')
  })

  it('tells light from dark by paper against ink alone', () => {
    expect(derive(sky).dark).toBe(false)
    expect(derive(presetById('nightFlight')!.theme).dark).toBe(true)
    expect(derive(presetById('nightFlight')!.theme).bar).toBe('#22273c')
  })
})
