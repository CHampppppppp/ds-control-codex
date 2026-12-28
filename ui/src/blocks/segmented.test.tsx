// SHAPE-08 (design.md §3.17 斜的纪律 5): a set of choices is a segmented control, several of them on at once with
// `several` (the days of a reminder); the content's own names (tags) stay chips. Same walk either way: one stop per option,
// ← → along the row and on to what stands beside it (`data-pad-segments=""`).
import { describe, expect, it, vi } from 'vitest'
import { fireEvent, render, screen } from '@testing-library/react'
import { Segmented } from '.'

const days = ['一', '二', '三', '四', '五', '六', '日'].map((label, i) => ({ value: i + 1, label, name: `周${label}` }))

describe('分段的多选 (SHAPE-08)', () => {
  it('turns one on or off and keeps what was on in its order', () => {
    const onChange = vi.fn()
    render(<Segmented several label="星期" options={days} values={[3, 1]} onChange={onChange} />)
    const row = screen.getByRole('group', { name: '星期' })
    expect(row.classList.contains('b-segmented')).toBe(true)
    expect(row.getAttribute('data-pad-segments')).toBe('')
    expect(screen.getByRole('button', { name: '周一' }).getAttribute('aria-pressed')).toBe('true')
    fireEvent.click(screen.getByRole('button', { name: '周五' }))
    expect(onChange).toHaveBeenLastCalledWith([3, 1, 5])
    fireEvent.click(screen.getByRole('button', { name: '周三' }))
    expect(onChange).toHaveBeenLastCalledWith([1])
  })

  it('holds a week, but one choice still holds at most six', () => {
    expect(() => render(<Segmented label="一天" options={days} value={1} onChange={() => {}} />)).toThrow(/at most 6/)
  })
})
