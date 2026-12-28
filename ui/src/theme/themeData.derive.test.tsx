// ST-05 · acceptance.md T1–T8 的自动部分：真 App、真桥、真焦点引擎，原生一边由 theme/testing.ts 按 AppBridge+Theme.swift 存。
// 已有的测试各守一部分；这里补它们没走到的：兼容读取、别处同时改、失败、容量边界。
import { act, fireEvent, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { t, type TextKey } from '../i18n'
import { currentTheme, derive, presets, themeVariables } from '.'
import { applyTheme } from './apply'
import { own, open, press, unsaved, pick } from '../test/themeDataRig'

describe('T1 预设和派生', () => {
  // 变量都在窗口根上，跟哪一页无关：不再挂整个 App 翻七页，直接按顺序穿七套（含深浅来回），看根上一个不差、没有残留。
  it('七预设依次穿上：窗口根上的每个变量都是派生值，换深浅没有残留', () => {
    const root = document.createElement('div')
    for (const preset of [...presets, presets[1], presets[0]]) {
      applyTheme(preset.theme, root)
      for (const [name, value] of Object.entries(themeVariables(preset.theme))) expect(root.style.getPropertyValue(name), `${preset.id} ${name}`).toBe(value)
      expect(root.dataset.tone).toBe(derive(preset.theme).dark ? 'dark' : 'light')
      expect(root.dataset.themeTex).toBe(preset.theme.tex)
    }
  })
})

describe('T2 改色、极限角', () => {
  // 五行是同一个件（themeWorkshop 逐行看过），这里改底色和警示两行；降级换质感由 degrade.test.ts 守。
  it('改两色、斜度 −20 / +20，存下的就是改的那一套', async () => {
    const { native, rig } = await open({ current: 'mine-1', mine: { 'mine-1': own } })
    for (const role of ['paper', 'alert'] as const) {
      // 同一个色值只列一次，用第一套有它的预设的名字。
      await pick(role, t(presets.find(preset => preset.theme.colors[role] === presets[6].theme.colors[role])!.name as TextKey))
      expect(currentTheme().colors[role], role).toBe(presets[6].theme.colors[role])
    }
    const slider = () => document.querySelector<HTMLElement>('.b-canvas-side [role="slider"]')!
    for (const angle of [-20, 20]) {
      const { adjustEvent } = await import('../blocks')
      for (let i = 0; i < 45 && Number(slider().getAttribute('aria-valuenow')) !== angle; i++)
        act(() => { slider().dispatchEvent(new CustomEvent(adjustEvent, { detail: { step: Math.sign(angle - Number(slider().getAttribute('aria-valuenow'))), repeat: true }, cancelable: true })) })
      await press(t('theme.workshop.save.action'))
      expect(native.block().mine!['mine-1']).toMatchObject({ name: own.name, angle, colors: { ...own.colors, paper: presets[6].theme.colors.paper, alert: presets[6].theme.colors.alert } })
      expect(document.documentElement.style.getPropertyValue('--lean-l')).toBe(themeVariables({ ...currentTheme(), angle })['--lean-l'])
    }
    fireEvent.click(screen.getByRole('button', { name: t('theme.tex.label') }))
    await press(t('theme.workshop.save.action'))
    expect(native.block().mine!['mine-1'].tex).toBe('holo')
    expect(unsaved()).toBe(false)
    rig.client.dispose()
  })
})
