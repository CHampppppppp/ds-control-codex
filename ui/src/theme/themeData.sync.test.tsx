// ST-05 · acceptance.md T1–T8 的自动部分：真 App、真桥、真焦点引擎，原生一边由 theme/testing.ts 按 AppBridge+Theme.swift 存。
// 已有的测试各守一部分；这里补它们没走到的：兼容读取、别处同时改、失败、容量边界。
import { act, cleanup, fireEvent, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { t } from '../i18n'
import { mountApp } from '../test/padRig'
import { currentTheme, defaultPreset, normalize, presets, type Theme } from '.'
import { rollPasses } from './roll'
import { type ThemeBlock } from './stored'
import { themeNative } from './testing'
import { own, settle, open, bar, rack, press, look, title, unsaved, ownNames, row, openRow, pick, escape } from '../test/themeDataRig'

describe('T6 各端一致', () => {
  it('存过以后别处再改同一套（dsctl theme set），页面跟着变，不当成没保存', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    await pick('slab', t('theme.preset.redLine.label'))
    await press(t('theme.workshop.save.action'))
    act(() => native.write(theme => { theme.mine!['mine-1'] = { ...theme.mine!['mine-1'], angle: 11, name: '终端改的' } }))
    await settle(80)
    expect(title()).toBe('终端改的')
    expect(currentTheme().angle).toBe(11)
    expect(unsaved()).toBe(false)
    rig.client.dispose()
  })

  it('没保存的一套的编号被别处用了：它换一个编号，保存不会盖掉那一套', async () => {
    const { native, rig } = await open()
    fireEvent.click(rack().getByRole('button', { name: t('theme.workshop.new.action') }))
    act(() => native.write(theme => { theme.mine = { 'mine-1': { ...own, name: '终端做的' } } }))
    await settle(120)
    expect(title()).toBe('晴空 2')
    expect(unsaved()).toBe(true)
    await press(t('theme.workshop.save.action'))
    expect(native.block().mine).toMatchObject({ 'mine-1': { name: '终端做的' }, 'mine-2': { name: '晴空 2' } })
    rig.client.dispose()
  })

  it('试色时窗口和原生看到的是试的颜色，配置一个字没写；离开以后回到在用的', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    const shown = () => (rig.messages.filter(message => message.type === 'themeShown').at(-1)!.payload.theme as Theme).colors.slab
    const kept = JSON.stringify(native.block())
    await openRow('slab')
    act(() => { [...row('slab').querySelectorAll<HTMLElement>('.b-swatches [role="radio"]')].find(swatch => swatch.getAttribute('aria-label') === '红线')!.focus() })
    await settle(20)
    expect(document.documentElement.style.getPropertyValue('--slab')).toBe('#e41f28')
    expect(shown()).toBe('#e41f28')
    // 色谱还开着就按 ⌘S：只认确认过的，没有确认过的改动就不写。
    fireEvent.keyDown(window, { key: 's', metaKey: true })
    await settle()
    await escape(row('slab'))
    expect(shown()).toBe(own.colors.slab)
    expect(unsaved()).toBe(false)
    expect(native.writes()).toEqual([])
    expect(JSON.stringify(native.block())).toBe(kept)
    await rig.open('设置')
    expect(currentTheme()).toEqual(normalize(own))
    rig.client.dispose()
  })

  it('重启：存下的一套读回来一字不差', async () => {
    const first = await open()
    await pick('acid', t('theme.preset.acidRain.label'))
    await press(t('theme.workshop.wear.action'))
    const block = structuredClone(first.native.block())
    first.rig.client.dispose()
    cleanup()
    const { rig } = await open(JSON.parse(JSON.stringify(block)) as ThemeBlock)
    expect(title()).toBe('晴空 2')
    expect(currentTheme()).toEqual(normalize({ ...defaultPreset.theme, colors: { ...defaultPreset.theme.colors, acid: '#4a2bff' } }))
    expect(unsaved()).toBe(false)
    rig.client.dispose()
  })

  it('设置 › 新的一套进工坊：在用的那套的副本，没保存，没写', async () => {
    const native = themeNative({ current: 'mine-1', mine: { 'mine-1': own } }), rig = await mountApp(native)
    await rig.open('设置', '通用')
    fireEvent.click(screen.getAllByRole('button', { name: t('theme.workshop.new.action') }).at(-1)!)
    await settle(60)
    expect(title()).toBe('桌面 2')
    expect(unsaved()).toBe(true)
    expect(native.writes()).toEqual([])
    await press(t('theme.workshop.save.action'))
    expect(native.block().mine!['mine-2']).toEqual({ ...own, name: '桌面 2' })
    fireEvent.click(screen.getByRole('button', { name: t('workshop.back.action') }))
    await settle(60)
    expect(document.querySelector('[data-pad-tabs] [role="tab"][aria-selected="true"]')?.textContent?.trim()).toBe('设置')
    rig.client.dispose()
  })
})

describe('T7 确认一步、取消还原', () => {
  it('连着换目标：前一色留一步，取消的那一色不留', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    await pick('paper', t('theme.preset.concrete.label'))
    await openRow('ink')
    act(() => { [...row('ink').querySelectorAll<HTMLElement>('.b-swatches [role="radio"]')].at(-1)!.focus() })
    await escape(row('ink'))
    expect(row('ink').querySelector('code')!.textContent).toBe(own.colors.ink.toUpperCase())
    expect(document.activeElement).toBe(row('ink').querySelector('summary'))
    await press(t('undo.action'))
    expect(currentTheme().colors).toEqual(own.colors)
    expect((bar().getByRole('button', { name: t('undo.action') }) as HTMLButtonElement).disabled).toBe(true)
    expect(native.writes()).toEqual([])
    rig.client.dispose()
  })
})

describe('T8 随机一套', () => {
  const roll = () => press(t('theme.roll.action'))
  const rolls = () => ownNames().filter(name => name.startsWith(t('theme.roll.name.label')))
  it('连随几次只有一套没保存的随机稿，手改的草稿不动；失败留稿；存了以后再随是另一套', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    await pick('slab', t('theme.preset.redLine.label'))
    for (let n = 0; n < 3; n++) { await roll(); expect(rolls()).toHaveLength(1); expect(rollPasses(currentTheme())).toBe(true) }
    expect(native.writes()).toEqual([])
    const rolled = structuredClone(currentTheme())
    native.failures.add('saveTheme')
    await press(t('theme.workshop.save.action'))
    expect(unsaved()).toBe(true)
    expect(currentTheme()).toEqual(rolled)
    native.failures.clear()
    await press(t('theme.workshop.save.action'))
    await roll()
    expect(rolls()).toHaveLength(2)
    await roll()
    expect(rolls()).toHaveLength(2)
    const kept = Object.values(native.block().mine!).find(theme => theme.name === t('theme.roll.name.label'))!
    expect(kept.colors).toEqual(rolled.colors)
    await look('桌面')
    expect(unsaved()).toBe(true)
    expect(currentTheme().colors.slab).toBe(presets[3].theme.colors.slab)
    expect(native.block().mine!['mine-1']).toEqual(own)
    expect(native.block().current).toBe('mine-1')
    rig.client.dispose()
  })

  // 满了存不下由 themeData.save 的 T4 和 ThemeWorkshop 的「counts the 32」守；这里只看随机稿的名字。
  it('随机稿的名字撞了往后排', async () => {
    const name = t('theme.roll.name.label')
    const { rig } = await open({ mine: { 'mine-1': { ...own, name } } })
    await roll()
    expect(title()).toBe(`${name} 2`)
    rig.client.dispose()
  })
})
