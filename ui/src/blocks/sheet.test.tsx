// R3-04 (design.md §3.13 B): what is read or written on the slab, the bar or a drawer is on a sheet (片) — the page's own
// ground and ink, square, one layer up. The blocks put themselves on it; the page does not choose.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { files, named, read, uiSource } from '../rules/scan'
import { Drawer, Footer, Sheet, SlabPanel } from '.'

const css = (file: string) => read(file).replace(/\/\*[\s\S]*?\*\//g, '')

describe('片 (R3-04)', () => {
  it('keeps the ground\'s colours before a surface changes them, and gives them to a sheet and to the boxes on a board', () => {
    const own = css(join(uiSource, 'blocks/sheet.css'))
    expect(own).toMatch(/:root, \[data-theme-scope\] \{ --b-sheet: var\(--paper\); --b-on-sheet: var\(--ink\);/)
    const face = own.match(/\[data-surface="sheet"\],\s*:is\(\[data-surface="slab"\], \[data-surface="bar"\], \[data-surface="drawer"\]\) :is\(\.b-field, \.b-field-area\)[^{]*\{([^}]*)\}/)
    expect(face, 'the sheet face covers a sheet and the boxes on the slab, the bar and a drawer').not.toBeNull()
    expect(face![1]).toMatch(/--paper: var\(--b-sheet\); --ink: var\(--b-on-sheet\);/)
    // On a board a box is solid, square, one layer up.
    expect(own).toMatch(/\.b-field-area > \.ui-textarea\):not\([^)]*\)[^{]*\{[^}]*clip-path: none;[^}]*background: var\(--paper\); \}/)
    // The shadow carries no weight, so the focus ring (also a box-shadow, refit.css) wins while it is there.
    expect(own).toMatch(/:where\([^{]*\.b-field-area > \.ui-textarea\):not\([^{]*\)\) \{\s*box-shadow: var\(--cast-1\); \}/)
    // SHAPE-06 (§3.17): a dropdown is never a white sheet on the board; it keeps its own head (inputs.css).
    expect(own).not.toMatch(/ui-select|mac-keyboard-trigger/)
  })

  it('knows where it stands: every surface that is not the ground says so', () => {
    render(<>
      <SlabPanel label="板"><Sheet label="曲线">·</Sheet></SlabPanel>
      <Footer inline hints={[]} />
    </>)
    expect(screen.getByRole('region', { name: '板' }).dataset.surface).toBe('slab')
    expect(screen.getByRole('group', { name: '曲线' }).dataset.surface).toBe('sheet')
    expect(document.querySelector('.b-footer')?.getAttribute('data-surface')).toBe('bar')
    render(<Drawer title="抽屉" onClose={() => undefined}>·</Drawer>)
    expect(document.querySelector('.b-drawer-body')?.getAttribute('data-surface')).toBe('drawer')
  })

  it('is not put around a whole panel: what stands in a SlabPanel stands on the slab (UI-0.6.1)', () => {
    render(<SlabPanel label="设置"><p>一行</p></SlabPanel>)
    expect(screen.getByText('一行').closest('[data-surface]')).toBe(screen.getByRole('region', { name: '设置' }))
  })

  it('is not chosen by a page: no page stylesheet paints a box on the slab its own ground', () => {
    const offenders = files(uiSource, ['.css']).filter(path => !path.includes('/blocks/') && !path.includes('/preview/'))
      .filter(path => /\[data-surface[^{]*\{[^}]*background/.test(css(path))).map(named)
    expect(offenders, '片由积木自己套上（sheet.css），页面不写').toEqual([])
  })
})
