import { describe, expect, it } from 'vitest'
import { codeForName, nameForCode, planIn, planOut, ownCodeBase } from './keyPlans'

// XP-104, 2026-12-22: what the page edits and what goes back to the App.
describe('key plans across the two systems', () => {
  const win = codeForName('SystemLeft')!
  it('gives a key a Mac lacks a code of its own, and finds it again', () => {
    expect(win).toBeGreaterThanOrEqual(ownCodeBase)
    expect(nameForCode(win)).toBe('SystemLeft')
    expect(codeForName('KeyC')).toBe(8)
  })
  it('writes back what was not edited exactly as it came', () => {
    for (const stored of [{ keyCodes: [55, 8] }, { keys: ['PrimaryLeft', 'KeyC'] }, { keys: { win: ['SystemLeft', 'KeyE'] }, mode: 'tap' as const }]) {
      for (const system of ['mac', 'win'] as const) expect(planOut(planIn(stored, system), system)).toEqual(stored)
    }
  })
  it('keeps a Mac plan as key codes when edited on a Mac', () => {
    const plan = planIn({ keyCodes: [55, 8] }, 'mac')
    expect(planOut({ ...plan, keyCodes: [55, 9] }, 'mac')).toEqual({ keyCodes: [55, 9] })
  })
  it('keeps the Mac keys and adds Windows its own when edited on Windows', () => {
    const plan = planIn({ keyCodes: [55, 4] }, 'win')                       // ⌘H: nothing on Windows
    expect(planOut({ ...plan, keyCodes: [win, codeForName('KeyD')!] }, 'win'))
      .toEqual({ keys: { mac: ['PrimaryLeft', 'KeyH'], win: ['SystemLeft', 'KeyD'] } })
  })
  it('edits this system\'s own list where there is one, and writes a new plan on Windows as Windows keys', () => {
    const both = planIn({ keys: { mac: ['PrimaryLeft', 'KeyH'], win: ['SystemLeft', 'KeyD'] } }, 'win')
    expect(both.keyCodes).toEqual([win, codeForName('KeyD')])
    expect(planOut({ keyCodes: [55, 8] }, 'win')).toEqual({ keys: { win: ['PrimaryLeft', 'KeyC'] } })
  })
})
