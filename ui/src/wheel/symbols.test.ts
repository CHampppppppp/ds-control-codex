// TB-04: the droplets' symbols have one source (symbols.txt); the drawings for the page and the names for the app are
// generated from it and from the installed lucide-react (run `node scripts/gen-wheel-symbols.mjs`).
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { repo } from '../rules/scan'
// @ts-expect-error: a plain .mjs script with no types
import { paths, readList, symbolsJson, symbolsSwift } from '../../../scripts/gen-wheel-symbols.mjs'
import dictionary from '../../../locales/zh-Hans.json'
import { isSymbol, symbolGroups } from './symbol'
import { symbolsMatching } from './SymbolGrid'

describe('the wheel symbols (TB-04)', () => {
  it('has symbols.json generated from the list and lucide-react', () => {
    expect(readFileSync(paths(repo).json, 'utf8')).toBe(symbolsJson(readList(repo), paths(repo).lucide))
  })

  it('has the app\'s names generated from the same list', () => {
    expect(readFileSync(paths(repo).swift, 'utf8')).toBe(symbolsSwift(readList(repo)))
  })

  it('is two or three hundred symbols, each group named in the dictionary', () => {
    const names = symbolGroups.flatMap(group => group.names)
    expect(names.length).toBeGreaterThanOrEqual(200); expect(names.length).toBeLessThanOrEqual(300)
    for (const { key } of symbolGroups) expect(dictionary, key).toHaveProperty([`wheel.symbol.group.${key}.name`])
    expect(isSymbol('star') && isSymbol('folder')).toBe(true)
    expect(isSymbol('github')).toBe(false); expect(isSymbol('constructor')).toBe(false)
  })

  it('finds symbols by name or by group', () => {
    expect(symbolsMatching('clip').flatMap(group => group.names)).toEqual(['clipboard', 'clipboard-paste', 'clipboard-list', 'paperclip'])
    expect(symbolsMatching('媒体').map(group => group.key)).toEqual(['media'])
    expect(symbolsMatching('zzzz')).toEqual([])
  })
})
