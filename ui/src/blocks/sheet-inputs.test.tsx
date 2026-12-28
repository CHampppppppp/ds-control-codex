// R3-19 · design.md §3.13 B: an input block standing on the slab (or the bar, or a drawer) is a sheet. The page does not
// choose: sheet.css reads `data-surface`. This holds every input block to that rule, so a new one (or a renamed class)
// that the rule no longer reaches fails here, and says which rule to extend.
import { describe, expect, it } from 'vitest'
import { render } from '@testing-library/react'
import type { ReactNode } from 'react'
import { join } from 'node:path'
import { read, uiSource } from '../rules/scan'
import { DecimalField, IntegerField, Select, TextArea, TextField } from '.'

/** The selector of the first rule in sheet.css that sets the sheet's ground (`--paper: var(--b-sheet)`). */
const sheetSelector = (() => {
  const code = read(join(uiSource, 'blocks/sheet.css')).replace(/\/\*[\s\S]*?\*\//g, '')
  const rule = [...code.matchAll(/([^{}]+)\{([^{}]*)\}/g)].find(([, , body]) => /--paper:\s*var\(--b-sheet\)/.test(body))
  if (!rule) throw new Error('sheet.css: no rule sets --paper: var(--b-sheet)')
  return rule[1].trim()
})()

const blocks: [string, ReactNode][] = [
  ['TextField', <TextField label="名字" value="" onCommit={() => {}} />],
  ['TextArea', <TextArea label="正文" value="" onCommit={() => {}} />],
  ['IntegerField', <IntegerField label="次数" value={1} onCommit={() => {}} />],
  ['DecimalField', <DecimalField label="比例" value={1} onCommit={() => {}} />],
]

describe('输入积木站在板上就是一张片 (design.md §3.13 B, R3-19)', () => {
  it.each(['slab', 'bar', 'drawer'])('on the %s', surface => {
    for (const [name, block] of blocks) {
      const view = render(<div data-surface={surface}>{block}</div>)
      const control = view.container.querySelector('input, textarea, .ui-select')!
      const sheeted: Element[] = []
      for (let node: Element | null = control; node && node !== view.container; node = node.parentElement) if (node.matches(sheetSelector)) sheeted.push(node)
      expect(sheeted.length, `${name} 站在 ${surface} 上不是一张片：把它的外层类名加进 ui/src/blocks/sheet.css 的片规则`).toBeGreaterThan(0)
      view.unmount()
    }
  })
  it('a dropdown is not: it wears the one head on every surface (SHAPE-06, design.md §3.17)', () => {
    const view = render(<div data-surface="slab"><Select label="选一个" value="a" onValueChange={() => {}}><option value="a">甲</option></Select></div>)
    for (let node: Element | null = view.container.querySelector('.ui-select'); node && node !== view.container; node = node.parentElement) expect(node.matches(sheetSelector)).toBe(false)
  })
  it('a sheet inside the slab is not sheeted again', () => {
    const view = render(<div data-surface="slab"><div data-surface="sheet"><TextField label="名字" value="" onCommit={() => {}} /></div></div>)
    const field = view.container.querySelector('.b-field')!
    expect(field.matches(sheetSelector)).toBe(false)
  })
})
