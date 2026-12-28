// SHAPE-06 (design.md §3.17 「下拉一种长相」): one head for every dropdown and every trigger that opens a picker, one list.
import { describe, expect, it } from 'vitest'
import { fireEvent, render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { read, uiSource } from '../rules/scan'
import { Select, SelectHead } from '.'

const css = (file: string) => read(join(uiSource, file)).replace(/\/\*[\s\S]*?\*\//g, '')

describe('下拉一种长相 (SHAPE-06)', () => {
  it('is as wide as its widest option, shows the short name, and has two heights', () => {
    render(<Select small pull label="去向" value="b" onValueChange={() => {}}>
      <option value="a">甲</option>
      <option value="b" label="ds-control">ds-control<small>GitHub · Lunar13737</small></option>
      <option value="c">一个很长很长的选项</option>
    </Select>)
    const head = screen.getByRole('combobox', { name: '去向' })
    expect(head.textContent, 'the head says the short name only').toBe('ds-control')
    expect(head.querySelector('.ui-select-value')?.getAttribute('data-widest')).toBe('一个很长很长的选项')
    expect(head.parentElement?.hasAttribute('data-small')).toBe(true)
    expect(head.hasAttribute('data-pad-r2')).toBe(true)
    fireEvent.click(head)
    const chosen = screen.getByRole('option', { name: /ds-control/ })
    expect(chosen.querySelector('small')?.textContent, 'the list keeps the second column').toBe('GitHub · Lunar13737')
    expect(chosen.getAttribute('aria-selected')).toBe('true')
    expect(chosen.hasAttribute('data-highlighted'), 'the chosen one is not drawn as the focused one').toBe(false)
  })

  it('ST-16 keeps an open list aligned with its trigger on window resize', () => {
    render(<Select label="去向" value="a" onValueChange={() => {}}><option value="a">甲</option></Select>)
    const head = screen.getByRole('combobox')
    fireEvent.click(head)
    const list = screen.getByRole('listbox')
    head.getBoundingClientRect = () => new DOMRect(130, 70, 160, 40)
    fireEvent(window, new Event('resize'))
    expect(list.style.left).toBe('130px')
    expect(list.style.top).toBe('116px')
    expect(document.activeElement).toBe(screen.getByRole('option'))
  })

  it('wears the same head on a trigger that opens a picker of its own', () => {
    render(<SelectHead label="按键" shown="⌘ + K" onOpen={() => {}} />)
    const head = screen.getByRole('button', { name: '按键' })
    expect(head.className).toBe('ui-select')
    expect(head.getAttribute('aria-haspopup')).toBe('dialog')
  })

  it('is drawn in one place: square, a 2px rule, the surface\'s own light ground; the list is the bar', () => {
    const inputs = css('blocks/inputs.css')
    expect(inputs).toMatch(/\.ui-select-shell > \.ui-select \{[^}]*border-bottom: 2px solid var\(--ink\);[^}]*border-radius: 0; clip-path: none;[^}]*background: color-mix\(in srgb, var\(--ink\) 8%, transparent\)/)
    expect(inputs).toMatch(/\.ui-dropdown-content \{[^}]*border-radius: 0;[^}]*background: var\(--bar\);[^}]*box-shadow: var\(--cast-3\)/)
    for (const file of ['blocks/refit.css', 'blocks/sheet.css', 'styles.css', 'blocks/blocks.css']) expect(css(file), file).not.toMatch(/\.ui-select[^{]*\{[^}]*(background|clip-path: polygon|width)/)
  })
})
