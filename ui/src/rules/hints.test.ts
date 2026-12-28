// TASTE-701 · 说明归位 (design.md §3.7). Every `.hint` of the pages has a page and a place in `hints.json`:
// 常驻 (shown whenever its page, drawer or picker is up), 情境 (the context panel), 帮助 (opened by the user), 悬停
// (a tooltip), 条件 (only in a state: empty, not connected, an error, a confirmation), 占位 (a field's placeholder),
// 按键 (the footer's key hints), 名字 / 值 (a name or a value kept under a `.hint` key), 原生 (drawn by the Mac app).
// A new hint needs a line in the table; the 常驻 total stays within the budget.
import { describe, expect, it } from 'vitest'
import dictionary from '../../../locales/zh-Hans.json'
import places from './hints.json'

const PLACES = ['常驻', '情境', '帮助', '悬停', '条件', '占位', '按键', '名字', '值', '原生']
/** On the page now: 常驻 (待帮助 went with taste/701-help: those 12 are in the help layer). */
const onPage = (place: string) => place === '常驻'
// 验收是 ≤ 100；701 做完是 42 条，调度定收紧到 50 锁住（只减不增）。
const BUDGET = 50
const uiHints = Object.keys(dictionary).filter(key => key.endsWith('.hint') && !key.startsWith('cli.') && !key.startsWith('app.'))
const table = Object.values(places as Record<string, Record<string, string>>).flatMap(keys => Object.entries(keys))

describe('说明归位 (TASTE-701)', () => {
  it('every hint of the pages has one line in ui/src/rules/hints.json, and no line is left for a removed key', () => {
    const listed = table.map(([key]) => key)
    expect(uiHints.filter(key => !listed.includes(key)), '加进 ui/src/rules/hints.json：它在哪一页、放在哪里').toEqual([])
    expect(listed.filter(key => !uiHints.includes(key)), '字典里已经没有，从 hints.json 里删掉').toEqual([])
    expect(listed.filter((key, index) => listed.indexOf(key) !== index)).toEqual([])
  })
  it('each place is one of the ten', () => {
    expect(table.filter(([, place]) => !PLACES.includes(place))).toEqual([])
  })
  it(`at most ${BUDGET} sentences stay on the pages (常驻)`, () => {
    expect(table.filter(([, place]) => onPage(place)).length).toBeLessThanOrEqual(BUDGET)
  })
})
