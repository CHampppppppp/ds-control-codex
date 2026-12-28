// DS Control (TSK-VIMIUM): the pure selection logic (lib/ds_gamepad_core.js).
import { describe, expect, it } from 'vitest'
import '../lib/ds_gamepad_core.js'

const core = globalThis.DsGamepadCore
const vp = { width: 1000, height: 800 }
const box = (id, left, top, width = 100, height = 30) => ({ id, rect: { left, top, width, height } })

// A 3×3 grid of buttons plus one far off to the right on the middle row.
const grid = [
  box('a', 100, 100), box('b', 400, 100), box('c', 700, 100),
  box('d', 100, 300), box('e', 400, 300), box('f', 700, 300),
  box('g', 100, 500), box('h', 400, 500), box('i', 700, 500),
]

const step = (items, from, direction) => {
  const index = core.pickNext(items, items.findIndex((x) => x.id === from), direction)
  return index < 0 ? null : items[index].id
}

describe('pickNext', () => {
  it('moves to the neighbour in each direction', () => {
    expect(step(grid, 'e', 'up')).toBe('b')
    expect(step(grid, 'e', 'down')).toBe('h')
    expect(step(grid, 'e', 'left')).toBe('d')
    expect(step(grid, 'e', 'right')).toBe('f')
  })

  it('hits a wall at the edges', () => {
    expect(step(grid, 'a', 'up')).toBeNull()
    expect(step(grid, 'a', 'left')).toBeNull()
    expect(step(grid, 'i', 'right')).toBeNull()
    expect(step(grid, 'i', 'down')).toBeNull()
  })

  it('prefers the same row over a nearer element slightly off it', () => {
    const items = [box('from', 0, 100), box('row', 600, 105), box('near', 250, 180)]
    expect(step(items, 'from', 'right')).toBe('row')
  })

  it('ignores what lies beside rather than ahead', () => {
    const items = [box('from', 400, 400), box('side', 420, 20, 100, 30), box('far', 900, 420)]
    // "side" is up, not right: right goes to "far".
    expect(step(items, 'from', 'right')).toBe('far')
  })

  it('does not count an element overlapping the current one as ahead', () => {
    const items = [box('from', 100, 100, 300, 100), box('inner', 150, 120, 50, 20)]
    expect(step(items, 'from', 'right')).toBeNull()
  })

  it('returns -1 for a bad current index or direction', () => {
    expect(core.pickNext(grid, -1, 'up')).toBe(-1)
    expect(core.pickNext(grid, 0, 'sideways')).toBe(-1)
  })
})

describe('pickInitial', () => {
  it('starts on the focused element when it is visible', () => {
    expect(grid[core.pickInitial(grid, vp, 'h')].id).toBe('h')
  })
  it('otherwise starts near the top-left third, skipping what is off screen', () => {
    const items = [box('off', 300, -200), ...grid]
    expect(items[core.pickInitial(items, vp, 'off')].id).toBe('e')
  })
  it('is -1 on an empty page', () => {
    expect(core.pickInitial([], vp)).toBe(-1)
  })
})

describe('snap', () => {
  it('keeps a selection that is still visible', () => {
    expect(core.snap(grid, 4, vp, { x: 450, y: 315 })).toEqual({ index: 4, snapped: false })
  })
  it('jumps to the visible element nearest where the selection was', () => {
    const scrolled = grid.map((item) => ({ ...item, rect: { ...item.rect, top: item.rect.top - 250 } }))
    // "e" is now at top 50, "b" off screen above; the old centre (450, 115) is nearest "e".
    const r = core.snap(scrolled, 1, vp, { x: 450, y: 115 })
    expect(scrolled[r.index].id).toBe('e')
    expect(r.snapped).toBe(true)
  })
  it('finds nothing when nothing is visible', () => {
    expect(core.snap([box('x', 0, 2000)], 0, vp, null)).toEqual({ index: -1, snapped: false })
  })
})

describe('kindOf and describe', () => {
  const el = (html) => { const d = document.createElement('div'); d.innerHTML = html; return d.firstElementChild }
  it('names what an element is', () => {
    expect(core.kindOf(el('<a href="/x">x</a>'))).toBe('link')
    expect(core.kindOf(el('<a>x</a>'))).toBe('other')
    expect(core.kindOf(el('<input>'))).toBe('input')
    expect(core.kindOf(el('<input type="search">'))).toBe('input')
    expect(core.kindOf(el('<input type="checkbox">'))).toBe('toggle')
    expect(core.kindOf(el('<input type="submit">'))).toBe('button')
    expect(core.kindOf(el('<textarea></textarea>'))).toBe('input')
    expect(core.kindOf(el('<select></select>'))).toBe('select')
    expect(core.kindOf(el('<div role="button"></div>'))).toBe('button')
    expect(core.kindOf(el('<li role="option" tabindex="-1">Python</li>'))).toBe('button')
    expect(core.kindOf(el('<div role="menuitemradio">Private</div>'))).toBe('toggle')
    expect(core.kindOf(el('<div role="switch"></div>'))).toBe('toggle')
    expect(core.kindOf(el('<div role="combobox"></div>'))).toBe('select')
    expect(core.kindOf(el('<div role="textbox"></div>'))).toBe('input')
  })
  it('labels with aria-label, aria-labelledby, selected option, then text, then placeholder', () => {
    expect(core.describe(el('<button aria-label="关闭">×</button>'))).toBe('关闭')
    const lbl = document.createElement('span'); lbl.id = 'repo-lbl'; lbl.textContent = 'Repository name'
    document.body.appendChild(lbl)
    const refInput = el('<input aria-labelledby="repo-lbl">')
    document.body.appendChild(refInput)
    expect(core.describe(refInput)).toBe('Repository name')
    lbl.remove(); refInput.remove()

    const sel = el('<select><option value="none">No .gitignore</option><option value="py" selected>Python</option></select>')
    expect(core.describe(sel)).toBe('Python')

    const b = el('<button>  打开\n 文件 </button>'); b.innerText = '  打开\n 文件 '
    expect(core.describe(b)).toBe('打开 文件')
    expect(core.describe(el('<input placeholder="搜索">'))).toBe('搜索')
    const long = el('<a></a>'); long.innerText = 'x'.repeat(200)
    expect(core.describe(long)).toHaveLength(80)

    // Form parameter wrapper label (`<div><div>source</div><input value="synthetic_events"></div>`) resolves `"source"` without leaking `value`
    const fieldWrap = el('<div><div>source</div><input type="text" value="synthetic_events"></div>')
    document.body.appendChild(fieldWrap)
    expect(core.describe(fieldWrap.querySelector('input'))).toBe('source')
    fieldWrap.remove()

    const namedInput = el('<input type="text" name="flush_every" value="25">')
    expect(core.describe(namedInput)).toBe('flush_every')
  })
})
