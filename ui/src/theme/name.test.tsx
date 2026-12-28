// R3-10: every place that shows the theme's name reads the one being worn (theme/current.ts). Wearing the seven presets
// and one of the player's own in turn, the 设置 › 通用 「改这套」 row (FIX-1208) says that theme's name. (Looking at a theme in 工坊 ›
// 主题 changes only its sample, never the worn name: src/test/themeWorkshop.tsx.)
import { act, fireEvent, render, renderHook } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t, type TextKey } from '../i18n'
import { currentThemeId, defaultPreset, presets, setCurrentTheme, type Theme } from '.'
import { themeName, useWornThemeName } from './entries'
import { section } from '../settings/sections/general'
import type { OwnTheme } from './stored'

const own: OwnTheme = { name: '夜里的桌子', shape: 'para', angle: -8, tex: 'glow', colors: { paper: '#020509', ink: '#ddf7ff', slab: '#19e3ff', acid: '#19e3ff', alert: '#ff7a1a' } }
const block = { current: 'night-desk', mine: { 'night-desk': own } }
const worn: [string, string, Theme][] = [
  ...presets.map(preset => [preset.id, t(preset.name as TextKey), preset.theme] as [string, string, Theme]),
  ['night-desk', own.name, { shape: 'para', angle: own.angle, tex: own.tex, colors: own.colors }],
]

describe('the theme name (R3-10)', () => {
  it('a preset by the dictionary, one of one\'s own by its saved name, anything else as it is', () => {
    expect(themeName('grid', block)).toBe(t('theme.preset.grid.label'))
    expect(themeName('night-desk', block)).toBe('夜里的桌子')
    expect(themeName('gone', block)).toBe('gone')
  })

  it('设置 › 通用 names each theme worn in turn, at the moment native says so', async () => {
    const f = fixture()
    f.envelope.config.theme = block
    function Harness() { return section.render(useDSControl(f.client, async () => true)) }
    const view = render(<PadProvider client={f.client}><Harness /></PadProvider>)
    await act(async () => f.initial())
    const row = () => view.container.querySelector('[data-setting="theme.edit"]')!
    for (const [id, name, theme] of worn) {
      await act(async () => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, theme: { id, theme } } }))
      expect(currentThemeId()).toBe(id)
      expect(row().textContent, id).toContain(name)
      for (const [other, otherName] of worn) if (other !== id && !name.includes(otherName)) expect(row().textContent, id).not.toContain(otherName)
    }
    view.unmount(); f.client.dispose(); setCurrentTheme(defaultPreset.theme, defaultPreset.id)
  })
})
