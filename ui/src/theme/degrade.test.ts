import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { applyTheme } from './apply'
import { budget, degradeReasons, drawnTexture, markDegrade, overBudget, recordFlip, resetDegrade, setDegrade, subscribeDegrade, watchDegrade } from './degrade'
import { presets } from './presets'
import { themeMessage } from './native'

const preset = (id: string) => presets.find(p => p.id === id)!.theme
const smooth = Array(30).fill(1000 / 60)
const janky = [...Array(20).fill(1000 / 60), 120]
const slow = Array(20).fill(1000 / 30)

/** Pretends the system's reduced-motion setting is `on`, with a change event the code can listen to. */
function systemReduced(on: boolean) {
  const listeners = new Set<() => void>()
  const query = { matches: on, addEventListener: (_: string, f: () => void) => listeners.add(f), removeEventListener: (_: string, f: () => void) => listeners.delete(f) }
  vi.spyOn(window, 'matchMedia').mockReturnValue(query as unknown as MediaQueryList)
  return { flip(next: boolean) { query.matches = next; listeners.forEach(f => f()) } }
}

beforeEach(() => resetDegrade())
afterEach(() => { vi.restoreAllMocks(); resetDegrade(); delete window.__dsControlPower })

describe('the flip budget', () => {
  it('passes a smooth flip, and fails one under budget.flipFps or with one frame over budget.flipWorstMs', () => {
    expect(overBudget(smooth)).toBe(false)
    expect(overBudget(slow)).toBe(true)
    expect(overBudget(janky)).toBe(true)
    expect(overBudget([budget.flipWorstMs - 1, 10, 10, 10])).toBe(false)
  })
  it('does not judge a flip with too few frames', () => {
    expect(overBudget([200, 200])).toBe(false)
  })
  it('falls back only after budget.strikes slow flips in a row; a smooth flip resets the count', () => {
    for (let i = 1; i < budget.strikes; i++) recordFlip(slow)
    recordFlip(smooth)
    for (let i = 1; i < budget.strikes; i++) recordFlip(slow)
    expect(degradeReasons()).toEqual([])
    recordFlip(janky)
    expect(degradeReasons()).toEqual(['overBudget'])
  })
})

describe('the three reasons', () => {
  it('draws the theme\'s own texture when nothing degrades, and 平涂 for each reason alone', () => {
    expect(drawnTexture('glow')).toBe('glow')
    setDegrade('lowPower', true)
    expect(drawnTexture('glow')).toBe('flat')
    expect(drawnTexture('holo')).toBe('flat')
    setDegrade('lowPower', false)
    setDegrade('overBudget', true)
    expect(drawnTexture('holo')).toBe('flat')
    setDegrade('overBudget', false)
    systemReduced(true)
    expect(degradeReasons()).toEqual(['reduced'])
    expect(drawnTexture('glow')).toBe('flat')
  })
  it('tells listeners only about real changes', () => {
    const heard = vi.fn()
    const stop = subscribeDegrade(heard)
    setDegrade('lowPower', true); setDegrade('lowPower', true); setDegrade('lowPower', false)
    expect(heard).toHaveBeenCalledTimes(2)
    stop()
  })
})

describe('the root marks', () => {
  it('keeps the chosen texture in data-theme-tex and draws data-tex as 平涂 while degraded, with the reasons', () => {
    const root = document.createElement('div')
    applyTheme(preset('grid'), root)
    expect(root.dataset).toMatchObject({ themeTex: 'glow', tex: 'glow' })
    expect(root.dataset.degrade).toBeUndefined()
    setDegrade('lowPower', true)
    markDegrade(root)
    expect(root.dataset).toMatchObject({ themeTex: 'glow', tex: 'flat', degrade: 'lowPower' })
    setDegrade('lowPower', false)
    markDegrade(root)
    expect(root.dataset).toMatchObject({ themeTex: 'glow', tex: 'glow' })
    expect(root.dataset.degrade).toBeUndefined()
  })
  it('follows the system setting, native Low Power Mode and slow flips once watched', () => {
    const root = document.createElement('div'), system = systemReduced(false)
    window.__dsControlPower = { low: false }
    applyTheme(preset('fogCoast'), root)
    const stop = watchDegrade(root)
    expect(root.dataset.tex).toBe('holo')
    system.flip(true)
    expect(root.dataset).toMatchObject({ tex: 'flat', degrade: 'reduced' })
    system.flip(false)
    window.__dsControlPower.set!(true)
    expect(root.dataset).toMatchObject({ tex: 'flat', degrade: 'lowPower' })
    window.__dsControlPower.set!(false)
    for (let i = 0; i < budget.strikes; i++) recordFlip(slow)
    expect(root.dataset).toMatchObject({ tex: 'flat', degrade: 'overBudget' })
    stop()
  })
  it('starts degraded when the window opens in Low Power Mode', () => {
    const root = document.createElement('div')
    window.__dsControlPower = { low: true }
    applyTheme(preset('grid'), root)
    const stop = watchDegrade(root)
    expect(root.dataset).toMatchObject({ tex: 'flat', degrade: 'lowPower' })
    stop()
  })
  it('forgets over-budget when the player chooses a texture again', () => {
    const root = document.createElement('div')
    applyTheme(preset('grid'), root)
    setDegrade('overBudget', true)
    applyTheme(preset('grid'), root)
    expect(degradeReasons()).toEqual(['overBudget'])
    applyTheme(preset('fogCoast'), root)
    expect(degradeReasons()).toEqual([])
    expect(root.dataset.tex).toBe('holo')
  })
  it('tells native windows the texture drawn, and the theme chosen', () => {
    setDegrade('lowPower', true)
    const message = themeMessage(preset('grid'))
    expect(message.theme.tex).toBe('glow')
    expect(message.derived.tex).toBe('flat')
  })
})
