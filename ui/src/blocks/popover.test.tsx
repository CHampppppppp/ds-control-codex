// R3-09 (design.md §3.13 E): a popover's shape is the block's — as wide as its content, at least 320px — never the page's.
import { describe, expect, it } from 'vitest'
import { fireEvent, render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { files, named, read, uiSource } from '../rules/scan'
import { Popover, Row, Rows } from '.'

const css = (file: string) => read(file).replace(/\/\*[\s\S]*?\*\//g, '')

describe('浮层 (R3-09)', () => {
  it('sizes itself by its content, at least 320px, and does not measure its rows as zero wide', () => {
    const own = css(join(uiSource, 'blocks/popover.css'))
    const panel = own.match(/\.b-popover-panel \{([^}]*)\}/)![1]
    expect(panel).toMatch(/width: max-content/)
    expect(panel).toMatch(/min-width: min\(320px, var\(--b-pop-room, 320px\)\)/)
    // `Rows` is a size container: inside a max-content box it would count as 0 wide (the 32px strip of 手柄外观).
    expect(own).toMatch(/\.b-popover-panel \.b-rows \{ container-type: normal; \}/)
    expect(css(join(uiSource, 'blocks/blocks.css'))).toMatch(/\.b-colorpad-panel \{[^}]*minmax\(320px, max-content\)/)
  })

  it('keeps a horizontal sheet straight, like a card (SHAPE-03), and round swatches round', () => {
    const own = css(join(uiSource, 'blocks/popover.css'))
    expect(own).not.toMatch(/\.b-popover\[data-across\][^{]*\{[^}]*clip-path/)
    const blocks = css(join(uiSource, 'blocks/blocks.css'))
    // The focus on a named swatch is a glowing ring in 光 round the circle, not a cut slice behind it.
    expect(blocks).toMatch(/\.b-swatches\[data-named\] > button\[data-pad-focus\]::before[^{]*\{ display: none; \}/)
    expect(blocks).toMatch(/button\[data-pad-focus\] > \.b-swatch-dot[^{]*\{[^}]*var\(--acid\)/)
    expect(blocks).toMatch(/button\[aria-checked="true"\] > \.b-swatch-dot[^{]*\{[^}]*var\(--slab\)/)
  })

  it('gets no width from a page', () => {
    const offenders = files(uiSource, ['.css']).filter(path => !path.includes('/blocks/') && !path.includes('/preview/'))
      .filter(path => /\.b-popover[^{]*\{[^}]*\b(min-|max-)?width\s*:/.test(css(path))).map(named)
    expect(offenders, '浮层的宽由 Popover 自己定（design.md §3.13 E），页面不写').toEqual([])
  })

  it('opens from its head', () => {
    render(<Popover label="外观" head="手柄外观"><Rows><Row title="配色">白</Row></Rows></Popover>)
    const details = screen.getByText('手柄外观').closest('details')!
    expect(details.open).toBe(false)
    fireEvent.click(screen.getByText('手柄外观'))
    expect(details.querySelector('.b-popover-panel .b-rows')).not.toBeNull()
  })

  it('stacks rows of choices, each scrolling sideways on its own, and says where it opened', () => {
    const seen: (DOMRect | null)[] = []
    const view = render(<Popover across label="外观" head="手柄外观" onOpen={panel => seen.push(panel)} rows={[<button key="a">甲</button>, <button key="b">乙</button>]} />)
    const details = screen.getByText('手柄外观').closest('details')!
    details.open = true; fireEvent(details, new Event('toggle'))
    expect(details.querySelectorAll('.b-popover-panel > .b-popover-row')).toHaveLength(2)
    expect(seen.at(-1)).not.toBeNull()
    view.unmount()
    expect(seen.at(-1)).toBeNull()
    const own = css(join(uiSource, 'blocks/popover.css'))
    expect(own).toMatch(/\.b-popover-row \{[^}]*overflow-x: auto/)
  })

  it('ST-04: puts the focus where `focus` says when it opens; without it, on the chosen one as before', () => {
    const view = render(<Popover label="色" head="面板" focus=".here"><button aria-checked="true" role="radio">候选</button><button className="here">一块</button></Popover>)
    const details = screen.getByText('面板').closest('details')!
    details.open = true; fireEvent(details, new Event('toggle'))
    expect(document.activeElement?.className).toBe('here')
    view.unmount()
    render(<Popover label="色" head="字色"><button>一块</button><button aria-checked="true" role="radio">候选</button></Popover>)
    const plain = screen.getByText('字色').closest('details')!
    plain.open = true; fireEvent(plain, new Event('toggle'))
    expect(document.activeElement?.textContent).toBe('候选')
  })
})
