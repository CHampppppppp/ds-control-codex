import { describe, expect, it } from 'vitest'
import { append, begin, commit, drop, historyLimit, keep, length, locate, move, offsets, redo, remove, split, trim, undo, whole } from './edit'
import { speech, threshold } from './activity'
import { collectTools, workshopTools } from '../registry'

const list = [{ source: 'a', start: 2, end: 5 }, { source: 'b', start: 10, end: 14 }]
describe('audio edit lists', () => {
  it('trims relative to one piece without altering its neighbours or accepting invalid boundaries', () => {
    expect(trim(list, 1, 0.2, 3)).toEqual([list[0], { source: 'b', start: 10.2, end: 13 }])
    for (const [i, from, to] of [[0, 0, 3], [-1, 0, 1], [2, 0, 1], [1, -1, 3], [1, 0, 5], [1, 2, 2], [1, NaN, 3], [1, 0, Infinity]]) {
      expect(trim(list, i, from, to)).toBe(list)
    }
  })
  it('keeps and removes ranges across source boundaries without shifting source samples', () => {
    expect(length(list)).toBe(7); expect(offsets(list)).toEqual([0, 3])
    expect(keep(list, 5, 1)).toEqual([{ source: 'a', start: 3, end: 5 }, { source: 'b', start: 10, end: 12 }])
    expect(remove(list, 1, 5)).toEqual([{ source: 'a', start: 2, end: 3 }, { source: 'b', start: 12, end: 14 }])
    expect(keep(list, -10, 20)).toEqual(list); expect(remove(list, -10, 20)).toEqual([])
    expect(keep(list, 1, 1)).toEqual([]); expect(remove(list, 4, 2)).toEqual(remove(list, 2, 4))
  })
  it('splits, appends, reorders and deletes pieces; boundaries leave the list intact', () => {
    expect(split(list, 2)).toEqual([{ source: 'a', start: 2, end: 4 }, { source: 'a', start: 4, end: 5 }, list[1]])
    for (const at of [-1, 0, 0.005, 3, 6.995, 7, 20]) expect(split(list, at)).toBe(list)
    expect(split([], 1)).toEqual([]); expect(keep([], 0, 1)).toEqual([])
    expect(locate([], 0)).toBeNull(); expect(locate(list, -1)).toBeNull()
    expect(locate(list, 4)).toEqual({ index: 1, into: 1 })
    expect(move(list, 0, 1)).toEqual([list[1], list[0]])
    for (const [a, b] of [[0, 0], [-1, 1], [2, 0], [0, 2], [0, -1]]) expect(move(list, a, b)).toBe(list)
    expect(drop(list, 0)).toEqual([list[1]])
    expect(append([], [whole({ id: 'c', seconds: 2 }), { source: 'a', start: 1, end: 1 }])).toEqual([{ source: 'c', start: 0, end: 2 }])
  })
  it('undoes and redoes exact source ranges, discards redo after an edit, and bounds history', () => {
    const a = begin(list), b = commit(a, remove(list, 1, 5))
    expect(undo(a)).toBe(a); expect(redo(a)).toBe(a); expect(commit(a, list)).toBe(a)
    expect(undo(b).present).toEqual(list); expect(redo(undo(b))).toEqual(b)
    expect(commit(undo(b), []).future).toEqual([])
    let history = a
    for (let n = 0; n < historyLimit + 5; n++) history = commit(history, [whole({ id: String(n), seconds: 1 })])
    expect(history.past).toHaveLength(historyLimit)
  })
})

describe('speech activity', () => {
  it('distinguishes tone from silence and preserves 150 ms on both sides', () => {
    const rms = [...Array(50).fill(-1000), ...Array(20).fill(-90), ...Array(50).fill(-1000)]
    expect(threshold(rms)).toBe(-500)
    expect(speech(rms)).toHaveLength(1)
    expect(speech(rms)[0][0]).toBeCloseTo(0.35); expect(speech(rms)[0][1]).toBeCloseTo(0.85)
    expect(speech([])).toEqual([]); expect(speech(Array(100).fill(-1000))).toEqual([])
    expect(speech([...Array(100).fill(-1000), ...Array(10).fill(-90)])[0][1]).toBeCloseTo(1.1)
  })
  it('merges short quiet gaps and drops isolated bursts shorter than 60 ms', () => {
    const silence = Array(100).fill(-1000)
    const burst = [...silence, ...Array(2).fill(-100), ...silence]
    expect(speech(burst)).toEqual([])
    const joined = [...silence, ...Array(10).fill(-100), ...Array(4).fill(-1000), ...Array(10).fill(-100), ...silence]
    expect(speech(joined)).toHaveLength(1)
    const padded = [...silence, ...Array(10).fill(-100), ...Array(18).fill(-1000), ...Array(10).fill(-100), ...silence]
    expect(speech(padded)).toHaveLength(1)
  })
})

describe('Workshop tools', () => {
  it('discovers actual tool files and orders contributions, rejecting duplicate ids', () => {
    expect(workshopTools.some(tool => tool.id === 'voice')).toBe(true)
    const tools = ['b', 'a'].map(id => ({ id, label: id, order: 1, render: () => null }))
    expect(collectTools(tools).map(tool => tool.id)).toEqual(['a', 'b'])
    expect(() => collectTools([tools[0], tools[0]])).toThrow(/defined twice/)
  })
})
