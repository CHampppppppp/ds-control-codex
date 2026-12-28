import { describe, expect, it } from 'vitest'
import type { Config, LayerFacts } from '../contracts'
import { baseSlots, describeKeys, inputOrder, keyShape } from './keyFacts'
import fixture from './keyFacts.fixture.json'

// The order within a layer is the page's to choose (`profileEntries` sorts); compare by path.
const sorted = (layers: Record<string, LayerFacts>) => Object.fromEntries(Object.entries(layers).map(([app, layer]) =>
  [app, { entries: [...layer.entries].sort((a, b) => a.path.localeCompare(b.path)), inherited: [...layer.inherited].sort((a, b) => a.path.localeCompare(b.path)) }]))

describe('AC-COVER B2: the stand-in says what the Swift describer says', () => {
  it('for every draft in the fixture', () => {
    for (const item of fixture.cases) {
      const reply = describeKeys(item.config as unknown as Config, fixture.selfBase)
      expect(reply.valid, item.name).toBe(true)
      if (reply.valid) expect(sorted(reply.layers), item.name).toEqual(sorted(item.layers as Record<string, LayerFacts>))
    }
  })
  it('walks the same base slots', () => {
    expect(baseSlots).toEqual(fixture.baseSlots)
    expect([...baseSlots, 'leftStick', 'rightStick']).toEqual(fixture.selfBaseSlots)
  })
  it('orders a chord’s and a hold’s keys as native does', () => {
    expect(inputOrder).toEqual(fixture.inputOrder)
  })
  it('hangs chords and sequences on their last key, regions on the touchpad, and L1 combos on their key', () => {
    expect(keyShape('triggers.chord:r1+circle')).toEqual({ key: 'circle', pattern: 'chord', combo: 'chord:r1+circle' })
    expect(keyShape('triggers.chord:circle+r1')).toEqual({ key: 'circle', pattern: 'chord', combo: 'chord:circle+r1' })
    expect(keyShape('triggers.seq:l1+l2>up,right')).toEqual({ key: 'right', pattern: 'seq', combo: 'seq:l1+l2>up,right' })
    expect(keyShape('triggers.tap:touchpadQ2')).toEqual({ key: 'touchpad', pattern: 'touch', combo: 'tap:touchpadQ2' })
    expect(keyShape('triggers.hold:lsDown+rsDown@1.0')).toEqual({ key: 'rightStickDown', pattern: 'hold', combo: 'hold:lsDown+rsDown@1.0' })
    expect(keyShape('triggers.seq:r3>r2Full')).toEqual({ key: 'r2', pattern: 'seq', combo: 'seq:r3>r2Full' })
    expect(keyShape('triggers.double:touchpadQ1')).toEqual({ key: 'touchpad', pattern: 'double', combo: 'double:touchpadQ1' })
    expect(keyShape('macro.cross')).toEqual({ key: 'cross', pattern: 'l1' })
    expect(keyShape('base.optionsHold')).toEqual({ key: 'options', pattern: 'hold' })
  })
})
