// R3-09 · 键位页的外观 (design.md §3.13 E): two rows — the themes, then the shell colours and 跟着手柄转; the theme the focus
// rests on is worn at once (no 用这套 here); the rack's last place goes to 工坊 › 主题.
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { t } from '../i18n'
import { storedTheme } from '../theme'
import { WorkshopNavigation } from '../workshop/navigation'
import { ScenePalette } from './ScenePalette'

function setup() {
  const wearTheme = vi.fn(async () => true), openWorkshop = vi.fn()
  const model = { appearance: { shell: '#ffffff', follow: true }, setAppearance: vi.fn(), envelope: undefined, snapshot: { theme: storedTheme({}) }, wearTheme } as never
  render(<WorkshopNavigation.Provider value={openWorkshop}><ScenePalette model={model} /></WorkshopNavigation.Provider>)
  const details = screen.getByText(t('scene.palette.title')).closest('details')!
  details.open = true; fireEvent(details, new Event('toggle'))
  return { details, wearTheme, openWorkshop }
}

describe('键位页的外观 (R3-09)', () => {
  it('is two rows: the themes, then the shell colours and the follow switch', () => {
    const { details } = setup()
    const rows = details.querySelectorAll('.b-popover-row')
    expect(rows).toHaveLength(2)
    expect(within(rows[0] as HTMLElement).getByRole('group', { name: t('scene.palette.themes.label') })).toBeTruthy()
    expect(within(rows[1] as HTMLElement).getByRole('switch', { name: t('scene.follow.action') })).toBeTruthy()
  })

  it('wears the theme the focus rests on, and its last place opens 工坊 › 主题', () => {
    vi.useFakeTimers()
    const { wearTheme, openWorkshop } = setup()
    const rack = within(screen.getByRole('group', { name: t('scene.palette.themes.label') }))
    act(() => { fireEvent.focus(rack.getByRole('button', { name: t('theme.preset.nightFlight.label') })) })
    act(() => { fireEvent.focus(rack.getByRole('button', { name: t('theme.preset.acidRain.label') })) })
    act(() => { vi.advanceTimersByTime(200) })
    expect(wearTheme.mock.calls).toEqual([['acidRain']])
    fireEvent.click(rack.getByRole('button', { name: t('scene.palette.workshop.action') }))
    expect(openWorkshop).toHaveBeenCalledWith({ tool: 'theme' })
    vi.useRealTimers()
  })
})
