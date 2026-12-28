// R3-18: Workshop keeps every tool mounted; a tool that dresses the whole window (工坊 › 主题 wears the theme it shows)
// does it only while it is the section open.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { Sections, useSectionShown } from '.'

function Says({ id }: { id: string }) { return <span data-testid={id}>{useSectionShown() ? 'open' : 'hidden'}</span> }

describe('Sections (R3-18)', () => {
  it('tells each mounted panel whether it is the open one', () => {
    const sections = [{ id: 'a', name: 'A' }, { id: 'b', name: 'B' }] as const
    const view = render(<Sections label="demo" sections={sections} value="a" onChange={() => {}} panels={{ a: <Says id="a" />, b: <Says id="b" /> }} />)
    expect(screen.getByTestId('a').textContent).toBe('open')
    expect(screen.getByTestId('b').textContent).toBe('hidden')
    view.rerender(<Sections label="demo" sections={sections} value="b" onChange={() => {}} panels={{ a: <Says id="a" />, b: <Says id="b" /> }} />)
    expect(screen.getByTestId('a').textContent).toBe('hidden')
    expect(screen.getByTestId('b').textContent).toBe('open')
  })
  it('is open outside any Sections', () => {
    render(<Says id="alone" />)
    expect(screen.getByTestId('alone').textContent).toBe('open')
  })
})
