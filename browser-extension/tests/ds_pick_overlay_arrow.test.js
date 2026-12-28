// GO-6: a drag's confirm shows the source, the target and an arrow between them; an offset drag points by its offset.
import { describe, expect, it } from 'vitest'
await import('../content_scripts/ds_pick_overlay.js')

const entry = (id, left, top) => ({ id, item: { id, label: id, rect: { left, top, width: 100, height: 20 } } })
const core = { visible: () => true }
const viewport = () => ({ width: 1200, height: 800 })

const draw = (arrow) => {
  // The overlay's root is closed; opened here so the test can read what was drawn.
  const attach = Element.prototype.attachShadow
  Element.prototype.attachShadow = function () { return attach.call(this, { mode: 'open' }) }
  try {
    const doc = document.implementation.createHTMLDocument('t')
    const overlay = globalThis.DsPickOverlay.create({ doc, core, viewport })
    const entries = [entry('1:0', 100, 100), entry('1:1', 500, 300)]
    overlay.draw({ open: true, entries, current: 0, candidateIds: new Set(['1:1']), arrow, bar: null, bubble: null })
    return doc.querySelector('[data-ds-gamepad]').shadowRoot
  } finally {
    Element.prototype.attachShadow = attach
  }
}

describe('drag arrow', () => {
  it('runs from the source centre to the target centre', () => {
    const root = draw({ from: '1:0', to: '1:1' })
    expect(root.querySelectorAll('.candidate-ring').length).toBe(1)
    expect(root.querySelectorAll('.ring').length).toBe(1)
    expect(root.querySelector('.arrow path').getAttribute('d')).toMatch(/^M150,110L550,310M550,310L/)
  })

  it('points by the offset', () => {
    const root = draw({ from: '1:0', dx: 240, dy: 0 })
    expect(root.querySelector('.arrow path').getAttribute('d')).toMatch(/^M150,110L390,110/)
  })

  it('draws nothing without one, or for an id not listed', () => {
    expect(draw(null).querySelector('.arrow')).toBeNull()
    expect(draw({ from: '9:9', to: '1:1' }).querySelector('.arrow')).toBeNull()
  })
})
