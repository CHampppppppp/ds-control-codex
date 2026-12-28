// TASTE-203: one focus look in the whole interface, and a slice that every piece shares.
import { describe, expect, it, vi } from 'vitest'
import { render } from '@testing-library/react'
import { join } from 'node:path'
import { files, named, read, uiSource } from '../rules/scan'
import { derive, presetById } from '../theme'
import { markFocus, Slice } from '.'
import { focusForm } from './slice'

const source = files(uiSource, ['.css', '.ts', '.tsx']).filter(path => !/\.test\.tsx?$/.test(path) && !path.includes('/preview/') && !path.includes('/test/'))
const css = (text: string) => text.replace(/\/\*[\s\S]*?\*\//g, '')

describe('focus (TASTE-203)', () => {
  it('has no second focus style anywhere: no rule styles :focus, :focus-visible, :focus-within or focus: utilities', () => {
    const found = source.flatMap(path => {
      const text = path.endsWith('.css') ? css(read(path)) : read(path)
      return text.split('\n').flatMap((line, i) => /:focus(-visible|-within)?\b|(["'`\s])focus(-visible|-within)?:[a-z[]/.test(line) ? [`${named(path)}:${i + 1}`] : [])
    })
    // The one allowed: styles.css turns the browser's outline off.
    expect(found.filter(place => !place.startsWith('ui/src/styles.css:')), '焦点只有一种样子：用 [data-pad-focus]（blocks.css），不另写 :focus').toEqual([])
    const reset = css(read(join(uiSource, 'styles.css'))).match(/[^{}]*:focus[^{]*\{[^}]*\}/g) ?? []
    expect(reset.map(rule => rule.replace(/\s+/g, ' ').trim())).toEqual([':focus, :focus-visible { outline: none; }'])
  })

  it('draws the focus in one place, from the theme, in the outline of what it is on (SHAPE-05)', () => {
    const blocks = css(read(join(uiSource, 'blocks/blocks.css')))
    // What you press turns 光 as a whole: the 光 behind it takes its corners (inherit), never a cut of its own.
    expect(blocks).toMatch(/\[data-pad-focus=""\]::before \{[^}]*border-radius: inherit;[^}]*background: var\(--acid\)/)
    expect(blocks).not.toMatch(/\[data-pad-focus[^{]*::before[^{]*\{[^}]*clip-path/)
    expect(blocks).toMatch(/\[data-pad-focus=""\], \[data-pad-focus=""\] \* \{ color: var\(--on-acid\) !important; \}/)
    expect(blocks).toMatch(/--focus-outline: drop-shadow\(1px 0 0 var\(--focus-line\)\)/)
    expect(blocks).not.toMatch(/\[data-pad-focus\] \{[^}]*clip-path/)
    // The ring's gap and outer line are the surface's the thing stands on.
    expect(blocks).toMatch(/\[data-surface\][^{]*\{ --b-ring-gap: var\(--paper\); --b-ring-line: var\(--ink\); \}/)
    const owners = source.filter(path => path.endsWith('.css') && /\[data-pad-focus[^{]*\{/.test(css(read(path)))).map(named)
    expect(owners).toEqual(['ui/src/blocks/blocks.css', 'ui/src/blocks/refit.css'])
    // What you write in and real things: a ring of 光 outside, an ink line round it, 2px of the surface between.
    const refit = css(read(join(uiSource, 'blocks/refit.css')))
    expect(refit).toMatch(/\[data-pad-focus="frame"\] \{ --b-ring: 0 0 0 2px var\(--b-ring-gap\), 0 0 0 5px var\(--acid\), 0 0 0 6px var\(--b-ring-line\);[^}]*box-shadow: var\(--b-ring\);/)
    // R3-02: the glow is the nearest theme scope's texture (theme/scope.css), read as a variable, and keeps the ring.
    expect(refit).toMatch(/\[data-pad-focus="frame"\] \{[^}]*filter: var\(--tex-frame-filter\)/)
    expect(refit).toMatch(/\{ box-shadow: var\(--b-ring\), 0 0 12px var\(--acid\); \}/)
    expect(refit).toMatch(/\[data-pad-round\]\[data-pad-focus=""\]::before \{ border-radius: 50%; \}/)
  })

  it('rings what you write in and real things, fills what you press (focusForm)', () => {
    const make = (html: string) => { const box = document.createElement('div'); box.innerHTML = html; return box.firstElementChild as HTMLElement }
    for (const html of ['<input class="ui-input">', '<textarea></textarea>', '<button class="ui-switch" role="switch"></button>', '<canvas></canvas>', '<div contenteditable="true"></div>'])
      expect(focusForm(make(html)), html).toBe('frame')
    const dots = make('<div class="b-swatches"><button></button></div>'), named = make('<div class="b-swatches" data-named=""><button></button></div>')
    expect(focusForm(dots.firstElementChild as HTMLElement)).toBe('frame')
    expect(focusForm(named.firstElementChild as HTMLElement)).toBe('')
    for (const html of ['<button></button>', '<div class="b-opt" role="switch"></div>', '<input type="range">', '<input type="checkbox">', '<div role="combobox"></div>'])
      expect(focusForm(make(html)), html).toBe('')
  })

  it('keeps focus findable when 光 is 底: the theme turns the outline on', () => {
    const sky = presetById('clearSky')!.theme
    expect(derive({ ...sky, colors: { ...sky.colors, acid: sky.colors.paper } }).focusLine).not.toBe('transparent')
    expect(derive(sky).focusLine).toBe('transparent')
  })

  it('marks one element with its height, without reading its style (focus-speed: no recalculation a step)', () => {
    const { container } = render(<button>a</button>)
    const a = container.querySelector('button')!
    Object.defineProperty(a, 'offsetHeight', { value: 52 })
    const read = vi.spyOn(window, 'getComputedStyle')
    const undo = markFocus(a, true)
    expect(read).not.toHaveBeenCalled()
    read.mockRestore()
    expect(a.getAttribute('data-pad-focus')).toBe('')
    expect(a.hasAttribute('data-pad-held')).toBe(true)
    expect(a.style.getPropertyValue('--slice-h')).toBe('52px')
    undo()
    expect(a.hasAttribute('data-pad-focus')).toBe(false)
    expect(a.hasAttribute('data-pad-held')).toBe(false)
    expect(a.style.getPropertyValue('--slice-h')).toBe('')
  })

  it('makes a static control relative for the 光 behind it, with a rule any positioned control beats', () => {
    const blocks = css(read(join(uiSource, 'blocks/blocks.css')))
    // In the bottom layer with no weight: a control's own position (any rule, Tailwind's utilities layer, inline) wins.
    expect(blocks).toMatch(/@layer theme \{ :where\(\[data-pad-focus\]\) \{ position: relative; \} \}/)
    expect(blocks).not.toMatch(/\[data-pad-focus\]\s*\{[^}]*position/)
  })

  it('cuts only the primary action (its fill and the focus in its place) with the four root factors and its own height', () => {
    const blocks = css(read(join(uiSource, 'blocks/blocks.css')))
    const rule = blocks.match(/\.ui-button--default:not\(\[data-round\]\)::before \{([^}]*)\}/)
    expect(rule?.[1]).toMatch(/var\(--slice-h, 0px\) \* var\(--cut-tl, 0\)/)
    for (const corner of ['tr', 'br', 'bl']) expect(rule?.[1]).toContain(`var(--cut-${corner}, 0)`)
    const { container } = render(<Slice fill="acid">草稿</Slice>)
    expect(container.querySelector<HTMLElement>('.b-slice')!.dataset.fill).toBe('acid')
  })
})
