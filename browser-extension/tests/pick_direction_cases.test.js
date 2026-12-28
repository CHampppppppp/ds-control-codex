// DS Control (PICK-PAD): the shared direction cases (Tests/Fixtures/pick-direction-cases.json). The Swift port
// (Sources/ds-pad/PickRules.swift, Tests/ds-padTests/PickRulesTests.swift) reads the same file.
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import '../lib/ds_gamepad_core.js'

const core = globalThis.DsGamepadCore
const shared = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../Tests/Fixtures/pick-direction-cases.json'), 'utf8'))
const rect = ([left, top, width, height]) => ({ left, top, width, height })

/** What the rules answer for one case, in the file's terms. */
const answer = (c) => {
  const items = c.items.map((x) => ({ id: x.id, rect: rect(x.rect) }))
  const index = (id) => items.findIndex((x) => x.id === id)
  const id = (i) => (i < 0 ? null : items[i].id)
  const viewport = c.viewport && { width: c.viewport[2], height: c.viewport[3] }
  switch (c.op) {
    case 'next': return id(core.pickNext(items, index(c.from), c.direction))
    case 'initial': return id(core.pickInitial(items, viewport, c.focused ?? null))
    case 'snap': {
      const r = core.snap(items, c.current == null ? -1 : index(c.current), viewport,
        c.lastCenter ? { x: c.lastCenter[0], y: c.lastCenter[1] } : undefined)
      return { id: id(r.index), snapped: r.snapped }
    }
    default: throw new Error(`unknown op ${c.op}`)
  }
}

const failing = () => shared.cases.filter((c) => JSON.stringify(answer(c)) !== JSON.stringify(c.expect)).map((c) => c.name)

describe('shared direction cases', () => {
  it('has cases of every kind', () => {
    expect(shared.version).toBe(1)
    expect(new Set(shared.cases.map((c) => c.op))).toEqual(new Set(['next', 'initial', 'snap']))
  })

  it('the page script keeps the same numbers as the file (and so as the app)', () => {
    expect(core.rules).toEqual(shared.rules)
  })

  for (const c of shared.cases) {
    it(c.name, () => expect(answer(c)).toEqual(c.expect))
  }

  // Changing any rule on this side makes a shared case fail: the file really pins the rules.
  for (const [key, value] of [['coneDegrees', 45], ['sideWeight', 1], ['bandBonus', 0], ['overlap', 0]]) {
    it(`a changed ${key} breaks a shared case`, () => {
      const saved = core.rules
      core.rules = { ...saved, [key]: value }
      try { expect(failing().length).toBeGreaterThan(0) } finally { core.rules = saved }
    })
  }
})
