// AC-COVER B3: a feel goes with its function, as `dsctl` does it (Configuration+Feels.swift `feelsCleared`). Both
// sides read `feels.cases.json`; `CLIFeelsTests.swift` checks the Swift side and writes the action list.
import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { belongings } from './belongings'
import cases from './feels.cases.json'
import { feelsCleared, letGo, hasOwnCue, ownFeel, ownResting, restsCleared, type FeelCleared } from './feels'

describe('a feel goes with its function', () => {
  for (const test of cases.cleared) {
    it(test.name, () => {
      expect(feelsCleared(test.before as unknown as Config, test.after as unknown as Config)).toEqual(test.cleared as FeelCleared[])
    })
  }
  it('takes the cleared feels out of the draft and leaves the rest', () => {
    const test = cases.cleared.find(item => item.name.startsWith("an App's own function stays"))!
    const next = letGo(test.before as unknown as Config, test.after as unknown as Config)
    expect(ownFeel(next, 'base.circle', null)).toBeUndefined()
    expect(ownFeel(next, 'base.circle', 'com.google.Chrome')).toEqual({ cue: 'click' })
  })
})

describe("a trigger's resting effect goes with the last function there", () => {
  const defaults = { macro: { r2: 'at' } } as unknown as Config   // the factory's L1 + R2
  for (const test of cases.rests) {
    it(test.name, () => {
      const before = test.before as unknown as Config, after = test.after as unknown as Config
      expect(restsCleared(before, after, defaults)).toEqual(test.cleared)
      const next = letGo(before, after, defaults)
      for (const { app, side } of test.cleared) expect(ownResting(next, side as 'l2' | 'r2', app)).toBeUndefined()
    })
  }
})

describe('the actions with a cue of their own', () => {
  it('are the native ones', () => {
    expect(cases.actions.filter(hasOwnCue)).toEqual(cases.ownCue)
  })
})

describe('FEEL-OWNER: what belongs to something goes with it', () => {
  it('the list of owners is the native one', () => {
    expect(belongings.map(({ path, owner }) => ({ path, owner }))).toEqual(cases.belongings)
  })
  for (const test of cases.letGo) {
    it(test.name, () => {
      const next = letGo(test.before as unknown as Config, test.after as unknown as Config) as unknown as { light?: { apps?: object }; macros?: object }
      expect(Object.keys(next.light?.apps ?? {}).sort()).toEqual(test.light)
      expect(Object.keys(next.macros ?? {})).toEqual(test.macros)
    })
  }
})
