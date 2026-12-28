import { describe, expect, it } from 'vitest'
import { copied, outcomeOf, plain, read, solidFor, tally, type Plan } from './rules'

describe('reading a throw', () => {
  it('reads dice as their values, coins as 1 and 0, and nothing when something is not lying flat', () => {
    expect(read(plain('d20', 1), [17])?.text).toBe('17')
    expect(read(plain('d6', 3), [3, 5, 6])).toEqual({ text: '3 5 6', faces: [3, 5, 6], total: 14 })
    expect(read(plain('coin', 4), [2, 1, 2, 1])).toEqual({ text: '0101', faces: [0, 1, 0, 1], total: 2 })
    expect(read(plain('d6', 2), [3, 0])).toBeNull()
    expect(read(plain('coin', 2), [1, 0])).toBeNull()
  })
  it('reads a ten-sided die\'s 0 as ten, and the percentile pair as tens and units with 00 0 as a hundred', () => {
    expect(read(plain('d10', 1), [10])?.text).toBe('10')
    expect(read(plain('d100', 1), [7, 3])?.faces).toEqual([73])
    expect(read(plain('d100', 1), [10, 5])?.faces).toEqual([5])       // 00 and 5
    expect(read(plain('d100', 1), [4, 10])?.faces).toEqual([40])      // 40 and 0
    expect(read(plain('d100', 1), [10, 10])?.faces).toEqual([100])
  })
  it('reads several dice as one number when asked: sum, highest, lowest, sum without the lowest', () => {
    const of = (mode: Parameters<typeof plain>[2], values: number[]) => read(plain('d6', values.length, mode), values)!
    expect(of('each', [3, 1, 6, 4]).text).toBe('3 1 6 4')
    expect(of('sum', [3, 1, 6, 4])).toEqual({ text: '14 ← 3 1 6 4', faces: [3, 1, 6, 4], total: 14 })
    expect(of('highest', [4, 17 % 7]).total).toBe(4); expect(of('lowest', [4, 2]).total).toBe(2)
    expect(of('dropLowest', [3, 1, 6, 4]).total).toBe(13)
    const sum = plain('d20', 2, 'highest'), thrown = read(sum, [4, 17])!
    expect(thrown.text).toBe('17 ← 4 17'); expect(copied(sum, thrown)).toBe('17')
    const bare = plain('d6', 2); expect(copied(bare, read(bare, [2, 5])!)).toBe('2 5')
    // One die, coins and the percentile pair read plainly whatever the mode.
    expect(read(plain('d6', 1, 'sum'), [5])?.text).toBe('5'); expect(read(plain('coin', 2, 'sum'), [1, 2])?.text).toBe('10')
    expect(read(plain('d100', 1, 'highest'), [7, 3])?.text).toBe('73')
    expect(plain('d6', 99).count).toBe(6)
  })
  it('picks a solid for the player\'s options and reads the option', () => {
    expect([2, 3, 4, 5, 6, 7, 8, 12, 20, 25, 33].map(solidFor)).toEqual(['coin', 'd6', 'd4', 'd10', 'd6', 'd8', 'd8', 'd12', 'd20', 'd100', 'd100'])
    const three: Plan = { ...plain('d6', 1), options: ['面', '饭', '粥'] }
    expect([1, 2, 3, 4, 5, 6].map(face => read(three, [face])?.text)).toEqual(['面', '饭', '粥', '面', '饭', '粥'])
    const seven: Plan = { ...plain('d8', 1), options: ['a', 'b', 'c', 'd', 'e', 'f', 'g'] }
    expect(read(seven, [7])?.text).toBe('g'); expect(read(seven, [8])).toBeNull()        // the eighth face: throw again
    const two: Plan = { ...plain('coin', 1), options: ['去', '不去'] }
    expect(read(two, [1])?.text).toBe('去'); expect(read(two, [2])?.text).toBe('不去')
  })
  it('knows a throw of all highest values or all ones, and coins all alike', () => {
    const of = (plan: Plan, values: number[]) => outcomeOf(plan, read(plan, values))
    expect(of(plain('d20', 1), [20])).toBe('crit'); expect(of(plain('d6', 2), [6, 6])).toBe('crit'); expect(of(plain('d6', 2), [6, 5])).toBeNull()
    expect(of(plain('d6', 2), [1, 1])).toBe('fumble'); expect(of(plain('d6', 2), [6, 0])).toBeNull()
    expect(of(plain('d100', 1), [10, 10])).toBe('crit'); expect(of(plain('d100', 1), [10, 1])).toBe('fumble')
    expect(of(plain('coin', 3), [1, 1, 1])).toBe('crit'); expect(of(plain('coin', 4), [2, 2, 2, 2])).toBe('crit'); expect(of(plain('coin', 2), [1, 1])).toBeNull()
  })
  it('tallies the throws: how often each value came up and the mean total', () => {
    const dice = tally('d6', [read(plain('d6', 2), [6, 1])!, read(plain('d6', 2), [6, 3])!])
    expect(dice.columns.map(column => column.seen)).toEqual([1, 0, 1, 0, 0, 2]); expect(dice.mean).toBe(8)
    const coins = tally('coin', [read(plain('coin', 2), [1, 2])!, read(plain('coin', 2), [1, 1])!])
    expect(coins.columns).toEqual([{ label: '0', seen: 1 }, { label: '1', seen: 3 }]); expect(coins.ones).toBe(0.75)
    const percent = tally('d100', [read(plain('d100', 1), [7, 3])!, read(plain('d100', 1), [10, 10])!, read(plain('d100', 1), [10, 5])!])
    expect(percent.columns.map(column => column.seen)).toEqual([1, 0, 0, 0, 0, 0, 0, 1, 0, 1]); expect(percent.columns[9].label).toBe('100')
    expect(tally('d20', []).mean).toBe(0)
  })
})
