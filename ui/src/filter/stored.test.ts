// FILTER: the page reads config.json's `filter` block, and the share text, exactly as Swift does
// (Sources/DSConfig/Configuration+Filter.swift). The same cases run in Tests/DSConfigTests/FilterConfigTests.swift.
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it, vi } from 'vitest'
import { CHAIN_MAX, filterIds, filterParams } from './model'
import { followStoredChain, readBlock, storedStep } from './stored'
import { decodeChain, encodeChain } from './share'
import { currentChain, setCurrentChain } from './current'
import cases from './cases.json'

const swift = readFileSync(resolve(process.cwd(), '../Sources/DSConfig/Configuration+Filter.swift'), 'utf8')

describe('filter: the page and Swift keep the same rules', () => {
  it('lists the same filters with the same numbers', () => {
    const listed = [...swift.matchAll(/\("(\w+)", \[(.*?)\]\),/g)]
    expect(listed.map(m => m[1])).toEqual(filterIds)
    for (const [, id, params] of listed) {
      const specs = [...params.matchAll(/Param\(name: "(\w+)", range: ([\d.]+)\.\.\.([\d.]+), step: ([\d.]+), value: ([\d.]+)\)/g)]
        .map(([, name, min, max, step, value]) => [name, { min: +min, max: +max, step: +step, value: +value }])
      expect(Object.fromEntries(specs)).toEqual(filterParams[id as keyof typeof filterParams])
    }
    expect(swift).toContain(`chainMax = ${CHAIN_MAX}`)
  })

  it('reads the blocks Swift reads, as Swift reads them', () => {
    for (const { block, current } of cases.validBlocks) {
      const read = readBlock(block)
      expect(read, JSON.stringify(block)).not.toBeNull()
      expect(read!.current.map(storedStep)).toEqual(current)
    }
  })

  it('refuses the blocks Swift refuses', () => {
    for (const { why, block } of cases.invalidBlocks) expect(readBlock(block), why).toBeNull()
  })

  it('writes and reads the share text as Swift does', () => {
    for (const { name, chain, text } of cases.encode) {
      const steps = chain.map(({ id, ...params }) => ({ id, params })) as Parameters<typeof encodeChain>[1]
      expect(encodeChain(name, steps)).toBe(text)
      expect(decodeChain(text)).toEqual({ ok: true, name, chain: steps })
    }
    for (const { text, error } of cases.invalidShare) {
      const decoded = decodeChain(text)
      expect(decoded.ok, text).toBe(false)
      if (!decoded.ok) expect(decoded.error, text).toBe(error)
    }
  })
})

describe('filter: the stored chain is drawn, with a cue on every switch after the first', () => {
  it('sets the chain, cues only on changes, ignores what the rules refuse', () => {
    setCurrentChain([])
    const cue = vi.fn()
    const follow = followStoredChain(cue)
    expect(follow([{ id: 'comic', ink: 2 }])).toBe(false)
    expect(currentChain()).toEqual([{ id: 'comic', params: { ink: 2 } }])
    expect(cue).not.toHaveBeenCalled()
    expect(follow([{ id: 'comic', ink: 2 }])).toBe(false)
    expect(follow([{ id: 'nope' }])).toBe(false)
    expect(follow(undefined)).toBe(false)
    expect(currentChain()).toEqual([{ id: 'comic', params: { ink: 2 } }])
    expect(follow([])).toBe(true)
    expect(cue).toHaveBeenCalledTimes(1)
    expect(currentChain()).toEqual([])
  })
})
