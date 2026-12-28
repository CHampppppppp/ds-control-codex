// R3-05 (design.md §3.13 G): the main actions sit in a row fixed to the bottom of the area that scrolls; at most three
// with words and one icon action; on the slab the primary one is reversed.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { read, uiSource } from '../rules/scan'
import { ActionRow, Button, DeleteButton, countActions } from '.'

const css = (file: string) => read(file).replace(/\/\*[\s\S]*?\*\//g, '')

describe('动作排 (R3-05)', () => {
  it('sticks to the bottom of its scroll area, in its surface\'s ground, and so does a card foot holding one', () => {
    const own = css(join(uiSource, 'blocks/actions.css'))
    expect(own).toMatch(/\.b-action-row \{ position: sticky; bottom: 0;/)
    // SHAPE-FIX: its backing is the face it stands on (the slab's scan lines too on a 全息 slab), one layer reaching its skirt.
    expect(own).toMatch(/\.b-action-row::before \{[^}]*inset: 0 0 calc\(-1 \* var\(--space-8\)\);[^}]*background: var\(--paper\);/)
    expect(own).toMatch(/\.b-action-row:not\([^{]*\)::before \{\s*background: var\(--tex-scan-face\) 0 var\(--b-scan-y, 0px\), var\(--paper\); \}/)
    expect(own).toMatch(/\.b-card-foot:has\(> \.b-action-row\) \{ position: sticky; bottom: 0;/)
    expect(css(join(uiSource, 'blocks/refit.css'))).toMatch(/\[data-surface="slab"\] \.ui-button--default(:not\(\[data-surface="sheet"\] \*\))? \{ --slab: var\(--on-slab\); color: var\(--slab-base\); \}/)
  })

  it('counts worded and icon actions', () => {
    expect(countActions(<><Button onClick={() => undefined}>保存</Button><Button onClick={() => undefined}>试</Button><DeleteButton label="删" onClick={() => undefined} /></>)).toEqual({ worded: 2, icons: 1 })
    expect(countActions([<Button key="a" onClick={() => undefined}>保存</Button>, <DeleteButton key="b" label="删" onClick={() => undefined} />])).toEqual({ worded: 1, icons: 1 })
  })

  it('renders its actions in one named group', () => {
    render(<ActionRow label="随手记"><Button onClick={() => undefined}>保存</Button></ActionRow>)
    expect(screen.getByRole('group', { name: '随手记' }).querySelector('button')?.textContent).toBe('保存')
  })

  it('no page writes a row of main actions over the action row\'s rule: pages use ActionRow, not a sticky row of their own', () => {
    const pages = ['components/MemosView.tsx', 'components/MacroShortcuts.tsx'].map(file => read(join(uiSource, file)))
    for (const page of pages) expect(page).toMatch(/<ActionRow/)
  })
})
