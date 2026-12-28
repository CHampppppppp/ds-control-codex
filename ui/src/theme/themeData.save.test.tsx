// ST-05 · acceptance.md T1–T8 的自动部分：真 App、真桥、真焦点引擎，原生一边由 theme/testing.ts 按 AppBridge+Theme.swift 存。
// 已有的测试各守一部分；这里补它们没走到的：兼容读取、别处同时改、失败、容量边界。
import { fireEvent, screen, within } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { t } from '../i18n'
import { currentTheme, defaultPreset, encodeTheme, normalize, presets, type Theme } from '.'
import { themeEntries, themeName } from './entries'
import { ownThemes, readOwn, storedTheme, type ThemeBlock } from './stored'
import { copyName, MAX_MINE, NAME_LENGTH } from './ThemeWorkshop'
import { own, settle, open, bar, rack, press, look, title, unsaved, ownNames, pick, saved, answer } from '../test/themeDataRig'

describe('T3 草稿、保存、离开', () => {
  // 保存以后撤销又是没保存：ThemeWorkshop 的「one history per theme」守。
  it('两套各有草稿：保存写对那一套，另一套还没保存', async () => {
    const other = { ...own, name: '书房', angle: -6 }
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own, 'mine-2': other } })
    await pick('slab', t('theme.preset.redLine.label'))
    await look('书房')
    await pick('acid', t('theme.preset.acidRain.label'))
    await press(t('theme.workshop.save.action'))
    expect(saved(rig)).toHaveLength(1)
    expect(saved(rig)[0]).toMatchObject({ id: 'mine-2', theme: { name: '书房', angle: -6, from: 'clearSky', colors: { ...own.colors, acid: '#4a2bff' } } })
    expect(native.block().mine!['mine-1']).toEqual(own)
    expect(native.block().current).toBe('mine-1')
    await look('桌面')
    expect(unsaved()).toBe(true)
    expect(currentTheme().colors.slab).toBe(presets[3].theme.colors.slab)
    rig.client.dispose()
  })

  it('改预设生成副本，撤销到底再保存仍记得从哪套来；预设不变', async () => {
    const { native, rig } = await open()
    await pick('acid', t('theme.preset.acidRain.label'))
    expect(title()).toBe('晴空 2')
    await press(t('undo.action'))
    await press(t('theme.workshop.save.action'))
    expect(native.block().mine!['mine-1']).toEqual({ name: '晴空 2', from: 'clearSky', ...defaultPreset.theme })
    expect(native.block().current).toBeUndefined()
    rig.client.dispose()
  })

  it('离开工坊先问：取消留在这里、草稿还在；放弃离开，什么都没写，回来是原样；没改过不问', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    const go = async (page: string) => { fireEvent.click([...document.querySelectorAll<HTMLElement>('[data-pad-tabs] [role="tab"]')].find(tab => tab.textContent?.trim() === page)!); await settle() }
    const at = () => document.querySelector('[data-pad-tabs] [role="tab"][aria-selected="true"]')?.textContent?.trim()
    await pick('slab', t('theme.preset.redLine.label'))
    await go('设置')
    expect(at()).toBe('工坊')
    await answer(false)
    expect(at()).toBe('工坊')
    expect(unsaved()).toBe(true)
    await go('设置'); await answer(true)
    expect(at()).toBe('设置')
    expect(native.writes()).toEqual([])
    expect(currentTheme()).toEqual(normalize(own))
    await rig.open('工坊', '主题')
    expect(unsaved()).toBe(false)
    await go('设置')
    expect(at()).toBe('设置')
    rig.client.dispose()
  })
})

describe('T4 容量、失败、删除', () => {
  const full = (n: number) => Object.fromEntries(Array.from({ length: n }, (_, i) => [`mine-${i + 1}`, { ...own, name: `套 ${i + 1}` }]))
  it('31 套还能存一套；32 套不发请求，草稿留着，删掉一套以后能存', async () => {
    const { native, rig } = await open({ mine: full(31) })
    fireEvent.click(rack().getByRole('button', { name: t('theme.workshop.new.action') }))
    await press(t('theme.workshop.save.action'))
    expect(Object.keys(native.block().mine!)).toHaveLength(MAX_MINE)
    fireEvent.click(rack().getByRole('button', { name: t('theme.workshop.new.action') }))
    const draft = title()!
    await press(t('theme.workshop.save.action'))
    expect(saved(rig)).toHaveLength(1)
    expect(screen.getByText(t('theme.workshop.full.status', { max: MAX_MINE }))).toBeTruthy()
    expect(unsaved()).toBe(true)
    await press(t('theme.workshop.wear.action'))
    expect(native.writes().filter(message => message.type === 'useTheme')).toEqual([])
    await look('套 7')
    await press(new RegExp(`^${t('action.delete.action')}`)); await answer(true)
    await look(draft)
    await press(t('theme.workshop.save.action'))
    expect(Object.values(native.block().mine!).map(theme => theme.name)).toContain(draft)
    expect(Object.values(native.block().mine!).map(theme => theme.name)).not.toContain('套 7')
    expect(Object.keys(native.block().mine!)).toHaveLength(MAX_MINE)
    rig.client.dispose()
  })

  it('保存失败：不穿上，草稿留着，再试能成；穿上失败：已存的副本留着，在用的不变', async () => {
    const { native, rig } = await open()
    await pick('slab', t('theme.preset.redLine.label'))
    native.failures.add('saveTheme')
    await press(t('theme.workshop.wear.action'))
    expect(native.writes().map(message => message.type)).toEqual(['saveTheme'])
    expect(unsaved()).toBe(true)
    expect(currentTheme().colors.slab).toBe(presets[3].theme.colors.slab)
    native.failures.clear(); native.failures.add('useTheme')
    await press(t('theme.workshop.wear.action'))
    expect(native.block().mine!['mine-1'].name).toBe('晴空 2')
    expect(native.block().current).toBeUndefined()
    expect(unsaved()).toBe(false)
    native.failures.clear()
    await press(t('theme.workshop.wear.action'))
    expect(native.block().current).toBe('mine-1')
    // 正在用而且没改：按钮不可用，不会再写。
    expect((bar().getByRole('button', { name: t('theme.workshop.wear.action') }) as HTMLButtonElement).disabled).toBe(true)
    rig.client.dispose()
  })

  it('删除先问：取消什么都不动；删掉在用的回到晴空', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    await press(new RegExp(`^${t('action.delete.action')}`)); await answer(false)
    expect(native.writes()).toEqual([])
    await press(new RegExp(`^${t('action.delete.action')}`)); await answer(true)
    expect(native.block()).toEqual({ current: 'clearSky', mine: {} })
    expect(ownNames()).toEqual([])
    expect(currentTheme()).toEqual(normalize(defaultPreset.theme))
    rig.client.dispose()
  })

  it('存一套的回话没回来以前再按保存：只发一次', async () => {
    const { native, rig } = await open()
    await pick('slab', t('theme.preset.redLine.label'))
    native.held.add('saveTheme')
    await press(t('theme.workshop.save.action')); await press(t('theme.workshop.save.action'))
    expect(saved(rig)).toHaveLength(1)
    rig.client.dispose()
  })
})

describe('T5 旧数据、坏值', () => {
  const { from: _, ...bare } = own
  it('旧形状、缺字段、坏值都读得出来，好的字段一个不动', () => {
    expect(readOwn('mine-1', { ...bare, shape: 'trap', angle: -6.5, tex: 'holo' })).toEqual({ ...bare, angle: -6.5, tex: 'holo' })
    expect(readOwn('mine-1', { ...bare, angle: 0 })!.angle).toBe(0)
    expect(readOwn('mine-1', own)).toEqual(own)
    // 缺的和坏的从它的来源那套拿，没有来源就从晴空拿。
    expect(readOwn('mine-1', { colors: { slab: '#ABCDEF', acid: 'lime' }, from: 'grid' })).toEqual({ name: 'mine-1', from: 'grid', ...presets[6].theme, colors: { ...presets[6].theme.colors, slab: '#abcdef' } })
    expect(readOwn('mine-1', { name: ' ', shape: 'round', angle: 'x', tex: 'shiny', colors: null })).toEqual({ name: 'mine-1', ...defaultPreset.theme })
    expect(readOwn('mine-1', { ...bare, angle: 99 })!.angle).toBe(20)
    for (const nothing of [null, undefined, 7, 'x', []]) expect(readOwn('mine-1', nothing)).toBeNull()
    expect(ownThemes(undefined)).toEqual({})
  })

  it('一套坏了不连累别的：清单、名字、在用的都读得出来，页面打得开', async () => {
    const block = { current: 'mine-2', mine: { 'mine-1': null, 'mine-2': { name: '缺色', angle: 3 }, 'mine-3': own } } as unknown as ThemeBlock
    expect(themeEntries(block).filter(entry => entry.own).map(entry => entry.name).sort()).toEqual(['桌面', '缺色'].sort())
    expect(themeName('mine-1', block)).toBe('mine-1')
    expect(storedTheme(block)).toEqual({ id: 'mine-2', theme: { ...defaultPreset.theme, angle: 3 } })
    const { native, rig } = await open(block)
    expect(title()).toBe('缺色')
    expect(ownNames()).toHaveLength(2)
    expect(unsaved()).toBe(false)
    // 只读不写：打开看一眼不改配置。
    expect(native.writes()).toEqual([])
    rig.client.dispose()
  })

  it('长名字复制出来是新名字，不超长，不切坏字', () => {
    const long = '长'.repeat(NAME_LENGTH), emoji = '🎮'.repeat(NAME_LENGTH)
    for (const name of [long, emoji]) {
      const two = copyName(name, [name]), three = copyName(name, [name, two])
      expect(new Set([name, two, three]).size).toBe(3)
      for (const made of [two, three]) { expect([...made].length).toBeLessThanOrEqual(NAME_LENGTH); expect(() => encodeURIComponent(made)).not.toThrow() }
      expect(two.endsWith(' 2')).toBe(true)
    }
  })

  it('粘贴坏文字：说哪里不对，正在看的、在用的、配置都不变', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    const before = JSON.stringify(currentTheme())
    await press(t('theme.workshop.share.action'))
    const drawer = within(screen.getByRole('dialog', { name: t('theme.workshop.share.action') }))
    const good = encodeTheme(own.name, own as Theme)
    for (const bad of [good.replace('dstheme:1', 'dstheme:9'), good.replace('/4/', '/44/'), good.replace('/flat/', '/shiny/'), good.replace('ffffff', 'fffffg'), 'dstheme:1/para', '乱码']) {
      fireEvent.change(drawer.getByRole('textbox', { name: t('theme.share.import.label') }), { target: { value: bad } })
      fireEvent.click(drawer.getByRole('button', { name: t('theme.share.import.action') }))
      expect(drawer.getByRole('alert').textContent!.length, bad).toBeGreaterThan(4)
      expect(JSON.stringify(currentTheme()), bad).toBe(before)
    }
    expect(ownNames()).toHaveLength(1)
    expect(native.writes()).toEqual([])
    rig.client.dispose()
  })
})
