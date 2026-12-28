import { t } from '../i18n'
import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { defaultSpec } from '../contracts/wheel'
import {
  appCells, cellsWrites, deleteWrites, dropletAt, dropletProblem, effectiveCells, levelAt, newWheelName, putDroplet,
  settingsWrites, shrinkProblem, specOf, storedSpec, wheelNames,
} from './wheels'

const rocket = { symbol: 'rocket', name: '复制', action: 'copy' }
const base = (extra: Partial<Config> = {}): Config => ({ schemaVersion: 1, base: {}, macro: {}, macros: {}, parameters: {}, slashText: '/', atText: '@', ...extra })

describe('CFG-WHEEL: every wheel in the configuration', () => {
  it('reads each wheel as its defaults with what the file says', () => {
    const config = base({ wheels: { media: { slots: 4, timing: { pickAt: 0.6 }, look: { color: '#ffcc00' } } } })
    expect(wheelNames(config)).toEqual(['main', 'media'])
    expect(specOf(config, 'main')).toEqual(defaultSpec('main'))
    expect(specOf(config, 'main').open).toBe('triggers'); expect(specOf(config, 'media').open).toBe('gesture')
    expect(specOf(config, 'media')).toMatchObject({ slots: 4, sticks: 'both', confirm: 'release', timing: { pickAt: 0.6, noneUnder: 0.3 }, look: { color: '#ffcc00', size: 1 } })
  })

  it('writes only what differs, keeps the droplets, and hands L2 + R2 over to the one that takes it', () => {
    const config = base({ wheels: { media: { cells: { up: rocket } } } })
    expect(storedSpec('main', { ...defaultSpec('main'), confirm: 'click' })).toEqual({ confirm: 'click' })
    expect(storedSpec('main', { ...defaultSpec('main'), confirmKey: 'square' })).toEqual({ confirmKey: 'square' })
    expect(storedSpec('main', { ...defaultSpec('main'), title: t('wheel.main.name') })).toEqual({})
    expect(storedSpec('media', { ...defaultSpec('media'), title: '媒体' })).toEqual({ title: '媒体' })
    expect(settingsWrites(config, 'media', { ...specOf(config, 'media'), open: 'triggers' })).toEqual([
      ['wheels.main', { open: 'gesture' }],
      ['wheels.media', { open: 'triggers', cells: { up: rocket } }],
    ])
    expect(settingsWrites(config, 'main', { ...specOf(config, 'main'), look: { ...specOf(config, 'main').look, size: 1.2 } }))
      .toEqual([['wheels.main', { look: { size: 1.2 } }]])
  })

  it('an app replaces droplets place by place, written into its own layer only', () => {
    const config = base({ wheel: { up: rocket, down: rocket }, apps: { 'com.apple.Safari': { base: { cross: 'copy' } } } as Config['apps'] })
    const [[path, apps]] = cellsWrites(config, 'main', 'com.apple.Safari', { down: { symbol: 'bookmark', name: '书签', action: 'copy' } })
    expect(path).toBe('apps')
    const next = base({ ...config, apps: apps as Config['apps'] })
    expect(next.apps?.['com.apple.Safari']).toMatchObject({ base: { cross: 'copy' } })
    expect(effectiveCells(next, 'main', 'com.apple.Safari')).toEqual({ up: rocket, down: { symbol: 'bookmark', name: '书签', action: 'copy' } })
    expect(effectiveCells(next, 'main', null)).toEqual({ up: rocket, down: rocket })
    // Emptied: the layer loses its wheels again.
    const [[, cleared]] = cellsWrites(next, 'main', 'com.apple.Safari', {})
    expect(appCells(base({ apps: cleared as Config['apps'] }), 'com.apple.Safari', 'main')).toEqual({})
    expect((cleared as Record<string, object>)['com.apple.Safari']).toEqual({ base: { cross: 'copy' } })
  })

  it('the main droplets stay in `wheel`; another wheel keeps them with its settings', () => {
    expect(cellsWrites(base(), 'main', null, { up: rocket })).toEqual([['wheel', { up: rocket }]])
    expect(cellsWrites(base(), 'main', null, {})).toEqual([['wheel', undefined]])
    const config = base({ wheels: { media: { slots: 4 } } })
    expect(cellsWrites(config, 'media', null, { up: rocket })).toEqual([['wheels.media', { slots: 4, cells: { up: rocket } }]])
    expect(cellsWrites(base({ wheels: { main: { cells: {} } } }), 'main', null, { up: rocket })).toEqual([['wheels.main', { cells: { up: rocket } }]])
  })

  it('refuses to shrink a wheel under its droplets, anywhere', () => {
    const config = base({ wheel: { upRight: rocket }, apps: { x: { wheels: { main: { cells: { up: { symbol: 'folder', name: 'f', folder: { up: { symbol: 'folder', name: 'g', folder: {} } } } } } } } } as never })
    expect(shrinkProblem(config, 'main', { slots: 4, depth: 3 })).toContain('右上')
    expect(shrinkProblem(base({ ...config, wheel: { up: rocket } }), 'main', { slots: 6, depth: 2 })).toContain('3 层')
    expect(shrinkProblem(base({ ...config, wheel: { up: rocket } }), 'main', { slots: 4, depth: 3 })).toBeNull()
  })

  it('names new wheels, at most eight, and deletes one with every app’s droplets of it', () => {
    expect(newWheelName(base())).toBe('wheel-2')
    expect(newWheelName(base({ wheels: Object.fromEntries(['a', 'b', 'c', 'd', 'e', 'f', 'g'].map(n => [n, {}])) }))).toBeNull()
    const config = base({ wheels: { media: {} }, apps: { x: { wheels: { media: { cells: { up: rocket } } } } } as never })
    expect(deleteWrites(config, 'media')).toEqual([['wheels.media', undefined], ['apps', { x: {} }]])
    expect(deleteWrites(config, 'main')).toEqual([])
  })

  it('puts droplets three levels deep', () => {
    let cells = putDroplet({}, ['up'], { symbol: 'folder', name: 'a', folder: {} })
    cells = putDroplet(cells, ['up', 'down'], { symbol: 'folder', name: 'b', folder: {} })
    cells = putDroplet(cells, ['up', 'down', 'left'], { image: 'assets/wheel/x.png', name: 'c', action: 'copy' })
    expect(dropletAt(cells, ['up', 'down', 'left'])?.name).toBe('c')
    expect(levelAt(cells, ['up', 'down'])).toEqual({ left: { image: 'assets/wheel/x.png', name: 'c', action: 'copy' } })
    expect(dropletAt(putDroplet(cells, ['up', 'down', 'left'], undefined), ['up', 'down'])?.folder).toEqual({})
    expect(() => putDroplet({}, ['up', 'down'], rocket)).toThrow('文件夹已不存在')
  })

  it('a droplet has a symbol or a picture, and a name (TB-04: no emoji)', () => {
    expect(dropletProblem({ symbol: 'rocket', name: 'x' })).toBeNull()
    expect(dropletProblem({ image: 'assets/wheel/a.svg', name: 'x' })).toBeNull()
    expect(dropletProblem({ image: '../a.png', name: 'x' })).toContain('PNG')
    expect(dropletProblem({ name: 'x' })).toBe(t('wheel.droplet.symbol.error'))
    expect(dropletProblem({ symbol: '🚀', name: 'x' })).toBe(t('wheel.droplet.symbol.error'))
    expect(dropletProblem({ symbol: 'rocket', name: ' ' })).toBe('名称须为 1–40 字，请修改')
  })
})

describe('wheel titles (CFG-WHEEL, maintainer 2026-11-25)', () => {
  it('a title is shown everywhere; the name and its gestures never change', async () => {
    const { wheelTitle, wheelTitles, renameWrites, titleProblem } = await import('./wheels')
    const config = { wheels: { media: { title: '媒体', slots: 4 }, 'wheel-3': {} } } as unknown as Config
    expect(wheelTitles(config)).toEqual({ main: t('wheel.main.name'), media: '媒体', 'wheel-3': 'wheel-3' })
    expect(wheelTitle(config, 'media')).toBe('媒体')
    expect(renameWrites(config, 'media', ' 播放 ')).toEqual([['wheels.media', { title: '播放', slots: 4 }]])
    expect(renameWrites(config, 'media', 'media')).toEqual([['wheels.media', { slots: 4 }]])
    expect(titleProblem('')).toContain('1–20'); expect(titleProblem('😀'.repeat(20))).toBeNull(); expect(titleProblem('😀'.repeat(21))).toContain('1–20')
  })
})
