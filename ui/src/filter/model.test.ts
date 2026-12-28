import { describe, expect, it } from 'vitest'
import { CHAIN_MAX, filterIds, filterParams, normalizeChain, paramOf } from './model'
import { drawnChain } from '../core/stage'

describe('filter chain', () => {
  it('keeps order, drops unknown numbers, clamps and steps the rest', () => {
    const chain = normalizeChain([{ id: 'comic', params: { levels: 9, ink: 1.3, nope: 2 } }, { id: 'pixel', params: {} }])
    expect(chain).toEqual([{ id: 'comic', params: { levels: 6, ink: 1.5 } }, { id: 'pixel', params: {} }])
    expect(paramOf(chain[1], 'size')).toBe(filterParams.pixel.size.value)
  })
  it('holds at most CHAIN_MAX steps', () => {
    expect(normalizeChain(Array.from({ length: 12 }, () => ({ id: 'pixel' as const, params: {} })))).toHaveLength(CHAIN_MAX)
  })
  it('gives every filter defaults inside their ranges', () => {
    for (const id of filterIds) for (const spec of Object.values(filterParams[id])) expect(spec.value).toBeGreaterThanOrEqual(spec.min)
  })
  it('drops the whole chain in Low Power Mode or over budget, keeps it under reduced motion', () => {
    const chain = normalizeChain([{ id: 'pixel', params: {} }])
    expect(drawnChain(chain, ['lowPower'])).toEqual([])
    expect(drawnChain(chain, ['overBudget'])).toEqual([])
    expect(drawnChain(chain, ['reduced'])).toBe(chain)
  })
})
