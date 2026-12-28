// TASTE-105: the stored theme is worn at once, without a reload; a switch plays the voice coils; the Swift presets
// (what dsctl and the configuration reader know) are the page's.
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { act, renderHook } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { fixture } from '../test/setup'
import { currentTheme, defaultPreset, followStoredTheme, normalize, presetById, presets, setCurrentTheme, storedTheme, type OwnTheme } from '.'

const own: OwnTheme = { name: '夜里的桌子', shape: 'para', angle: -8, tex: 'glow', colors: { paper: '#020509', ink: '#ddf7ff', slab: '#19e3ff', acid: '#19e3ff', alert: '#ff7a1a' } }

describe('the stored theme', () => {
  it('reads 晴空 from a configuration without a theme, and what a theme block names otherwise', () => {
    expect(storedTheme(undefined)).toEqual({ id: 'clearSky', theme: defaultPreset.theme })
    expect(storedTheme({})).toEqual({ id: 'clearSky', theme: defaultPreset.theme })
    expect(storedTheme({ current: 'grid' })).toEqual({ id: 'grid', theme: presetById('grid')!.theme })
    const { name: _, ...look } = own
    expect(storedTheme({ current: 'night-desk', mine: { 'night-desk': own } })).toEqual({ id: 'night-desk', theme: look })
    expect(storedTheme({ current: 'gone' }).id).toBe('clearSky')
  })

  it('wears each change once, and cues every change after the first', () => {
    const cue = vi.fn(), follow = followStoredTheme(cue)
    expect(follow({ id: 'grid', theme: presetById('grid')!.theme })).toBe(false)
    expect(currentTheme()).toEqual(normalize(presetById('grid')!.theme))
    expect(cue).not.toHaveBeenCalled()
    expect(follow({ id: 'grid', theme: presetById('grid')!.theme })).toBe(false)
    expect(follow({ id: 'fogCoast', theme: presetById('fogCoast')!.theme })).toBe(true)
    expect(currentTheme().tex).toBe('holo')
    expect(cue).toHaveBeenCalledOnce()
    expect(follow(undefined)).toBe(false)
    expect(follow({ id: 'x', theme: { ...own, shape: 'round' } as never })).toBe(false)
    expect(cue).toHaveBeenCalledOnce()
    setCurrentTheme(defaultPreset.theme)
  })

  it('switches the page when native says the stored theme changed, with a voice-coil cue', async () => {
    const f = fixture()
    const hook = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    const status = (id: string) => f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, theme: { id, theme: presetById(id)!.theme } } })
    await act(async () => status('nightFlight'))
    expect(currentTheme().colors.paper).toBe('#0b1026')
    expect(f.messages.filter(m => m.type === 'padCue')).toEqual([])
    await act(async () => status('nightFlight'))
    await act(async () => status('redLine'))
    expect(currentTheme().colors.slab).toBe('#e41f28')
    expect(f.messages.filter(m => m.type === 'padCue').map(m => m.payload)).toEqual([{ cue: 'activate', pan: 0 }])
    hook.unmount(); f.client.dispose()
    setCurrentTheme(defaultPreset.theme)
  })

  it('wears and stores themes through native', async () => {
    const f = fixture()
    const hook = renderHook(() => useDSControl(f.client))
    await act(async () => f.initial())
    let done: Promise<boolean>
    act(() => { done = hook.result.current.wearTheme('grid') })
    expect(f.messages.at(-1)).toMatchObject({ type: 'useTheme', payload: { id: 'grid' } })
    await act(async () => { f.reply(f.messages.length - 1, { current: 'grid' }); expect(await done).toBe(true) })
    act(() => { done = hook.result.current.saveTheme('night-desk', own) })
    expect(f.messages.at(-1)).toMatchObject({ type: 'saveTheme', payload: { id: 'night-desk', theme: own } })
    await act(async () => { f.reply(f.messages.length - 1, { id: 'night-desk' }); expect(await done).toBe(true) })
    act(() => { done = hook.result.current.saveTheme('night-desk', null) })
    expect(f.messages.at(-1)).toMatchObject({ type: 'saveTheme', payload: { id: 'night-desk', theme: null } })
    await act(async () => { f.reject(f.messages.length - 1, 'INVALID_MESSAGE'); expect(await done).toBe(false) })
    hook.unmount(); f.client.dispose()
  })

  it('has the same seven presets as Swift (Sources/DSConfig/Configuration+Theme.swift)', () => {
    const swift = readFileSync(resolve(process.cwd(), '../Sources/DSConfig/Configuration+Theme.swift'), 'utf8')
    const found = [...swift.matchAll(/preset\("(\w+)", "(\w+)", (-?\d+(?:\.\d+)?), "(\w+)", "(#\w{6})", "(#\w{6})", "(#\w{6})", "(#\w{6})", "(#\w{6})"\)/g)]
      .map(([, id, shape, angle, tex, paper, ink, slab, acid, alert]) => ({ id, theme: { shape, angle: Number(angle), tex, colors: { paper, ink, slab, acid, alert } } }))
    expect(found).toEqual(presets.map(({ id, theme }) => ({ id, theme })))
    expect(swift).toContain(`defaultID = "${defaultPreset.id}"`)
  })
})
