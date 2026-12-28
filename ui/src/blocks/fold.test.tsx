// R3-17 (design.md §3.13 F): a fold holds at least four rows, and only on a page that would not fit unfolded.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { t } from '../i18n'
import { OpenRow, RareRows, SettingsColumn, fitRows, folds } from '.'

const rows = (n: number) => Array.from({ length: n }, (_, i) => <OpenRow key={i} setting={`demo.${i}`} title={`第 ${i + 1} 项`} onOpen={() => {}} />)

describe('折叠的规矩 (R3-17)', () => {
  it('folds four or more rare rows, and only on a page longer than fitRows', () => {
    expect(fitRows).toBe(9)
    // 1 and 3 rare rows never fold, however long the page.
    for (const page of [5, 9, 10, 30]) { expect(folds(1, page)).toBe(false); expect(folds(3, page)).toBe(false) }
    // 4 rare rows fold only when the page would not fit.
    expect(folds(4, 9)).toBe(false)
    expect(folds(4, 10)).toBe(true)
    // 10 rare rows alone already make the page too long.
    expect(folds(10, 10)).toBe(true)
  })

  it.each([
    [1, 12, false], [3, 12, false], [4, 9, false], [4, 12, true], [10, 10, true],
  ])('%i rare rows on a page of %i rows: folded %s', (count, page, folded) => {
    render(<SettingsColumn context={{}} name="测试"><RareRows setting="more.demo" count={count} pageRows={page}>{rows(count)}</RareRows></SettingsColumn>)
    expect(!!screen.queryByRole('button', { name: new RegExp(t('settings.more.title')) })).toBe(folded)
    // Unfolded: listed in place, under a small heading.
    expect(screen.queryAllByText(/^第 \d+ 项$/).length).toBe(folded ? 0 : count)
    expect(!!screen.queryByRole('group', { name: t('settings.rare.title') })).toBe(!folded)
  })

  it('folds into an expander where there is no layer host (a card)', () => {
    render(<RareRows count={5} pageRows={12}>{rows(5)}</RareRows>)
    expect(screen.getByRole('button', { name: t('settings.more.label', { count: 5 }) }).getAttribute('aria-expanded')).toBe('false')
  })
})
