import { describe, expect, it, vi } from 'vitest'
import { currentTheme, defaultPreset, normalize, presets, setCurrentTheme, subscribeTheme } from '.'

describe('the current theme', () => {
  it('starts at the default preset and tells subscribers about a switch once', () => {
    expect(currentTheme()).toEqual(normalize(defaultPreset.theme))
    const heard = vi.fn()
    const stop = subscribeTheme(heard)
    setCurrentTheme(presets[6].theme)
    setCurrentTheme(presets[6].theme)
    expect(heard).toHaveBeenCalledOnce()
    expect(currentTheme().colors.slab).toBe('#19e3ff')
    stop()
    setCurrentTheme(defaultPreset.theme)
    expect(heard).toHaveBeenCalledOnce()
  })

  it('normalises what it is given', () => {
    setCurrentTheme({ ...defaultPreset.theme, angle: 90 })
    expect(currentTheme().angle).toBe(20)
    setCurrentTheme(defaultPreset.theme)
  })
})
