// ST-15 · 系统边界：顶栏角上的锁、通知计数、刷新，通知页（只有通知），
// 断开时的刷新，设置 › 通用的语言。鼠标、键盘之外，手柄也要走得到、读屏有名字、每一下一个提示、○ 回到原处。
// 顶栏的样子已锁定（STAGE design §页眉）：这里只查输入和读屏，不查外观。
import { act, render } from '@testing-library/react'
import { t } from '../i18n'
import { FloatingKeyboard } from '../keyboard/overlay'
import { PanelForm } from '../memo/PanelForm'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { focusableSelector } from '../pad/controls'
import { accessibleName, backHome, cueProblems, leftovers, mountApp, pageStops, stageFixture, standing, stateProblems, unnamed } from './padRig'

const realHeight = window.innerHeight
beforeAll(() => { Object.defineProperty(window, 'innerHeight', { configurable: true, value: 100_000 }) })
afterAll(() => { Object.defineProperty(window, 'innerHeight', { configurable: true, value: realHeight }) })

const corner = () => [...document.querySelectorAll<HTMLElement>(focusableSelector)].filter(element => element.closest('.top-bar .tb-corner'))
const pageTab = () => document.querySelector<HTMLElement>('[data-pad-tabs] [role="tab"][aria-selected="true"]')!
const bell = () => document.querySelector<HTMLElement>('.top-bar [data-pad-closes]')!
const sentSince = (messages: { type: string }[], from: number) => messages.slice(from).map(message => message.type).filter(type => !type.startsWith('pad'))

describe('ST-15 系统边界', () => {
  it('顶栏角上（锁、通知、刷新）：有名字，手柄从页签 ↑ 进去，← → 在里面走，○ 回到页签', async () => {
    const rig = await mountApp(stageFixture())
    rig.mode()
    expect(unnamed(corner())).toEqual([])
    act(() => pageTab().focus()); await rig.pad('down'); act(() => pageTab().focus())
    const up = await rig.press('up')
    expect(corner()).toContain(standing())
    expect(cueProblems(up)).toBeNull()
    const visited = new Set([standing()])
    for (let i = 0; i < corner().length; i++) { await rig.pad('right'); visited.add(standing()) }
    for (let i = 0; i < corner().length; i++) { await rig.pad('left'); visited.add(standing()) }
    expect(corner().filter(element => !visited.has(element)).map(accessibleName)).toEqual([])
    const home = await backHome(rig)
    expect(home.problems).toEqual([])
    expect(standing()).toBe(pageTab())
  })

  it('通知（提醒中心）：✕ 打开、里面每一站有名字、○ 一下关上回到铃铛；翻页条不残留选中', async () => {
    const native = stageFixture()
    native.snapshot.permissions = { accessibility: 'denied', inputMonitoring: 'unknown', microphone: 'denied' }   // a few notices with actions
    const rig = await mountApp(native)
    rig.mode()
    act(() => bell().focus()); await rig.pad('down'); act(() => bell().focus())
    expect(cueProblems(await rig.press('confirm'))).toBeNull()
    expect(bell().getAttribute('aria-pressed')).toBe('true')
    expect(document.querySelector('[data-pad-page]')?.getAttribute('data-pad-page')).toBe('diagnostics')
    expect(unnamed()).toEqual([])
    expect(stateProblems()).toEqual([])
    const inside = pageStops().find(element => accessibleName(element).includes(t('topbar.permissions.grant.action')))!
    act(() => inside.focus())
    expect(cueProblems(await rig.press('back'))).toBeNull()
    expect(standing()).toBe(bell())
    expect(bell().getAttribute('aria-pressed')).toBe('false')
    expect(stateProblems()).toEqual([])
    expect(leftovers()).toEqual([])
  })

  it('锁：锁着时 ✕ 解开（一个提示、发给原生）；开着时 ✕ 拒绝并在底栏说为什么', async () => {
    const native = stageFixture()
    native.snapshot.desktopEnabled = false
    const rig = await mountApp(native)
    rig.mode()
    const lock = () => document.querySelector<HTMLElement>('.top-bar .tb-lock')!
    act(() => lock().focus()); await rig.pad('down'); act(() => lock().focus())
    const from = native.messages.length
    expect(cueProblems(await rig.press('confirm'))).toBeNull()
    expect(sentSince(native.messages, from).length).toBeGreaterThan(0)

    const open = await mountApp(stageFixture())
    open.mode()
    const unlocked = [...document.querySelectorAll<HTMLElement>('.top-bar .tb-lock')].at(-1)!
    act(() => unlocked.focus()); await open.pad('down'); act(() => unlocked.focus())
    expect((await open.press('confirm')).now).toEqual(['deny'])
  })

  it('没连上：角上的「刷新连接」是一个大按钮，手柄走得到、✕ 发刷新', async () => {
    const native = stageFixture()
    native.snapshot.connection = { ...native.snapshot.connection, state: 'notDetected' }
    const rig = await mountApp(native)
    rig.mode()
    const refresh = corner().find(element => accessibleName(element) === '刷新连接')!
    expect(refresh).toBeTruthy()
    act(() => pageTab().focus()); await rig.pad('down'); act(() => pageTab().focus())
    await rig.pad('up')
    for (let i = 0; i < corner().length && standing() !== refresh; i++) await rig.pad('right')
    expect(standing()).toBe(refresh)
    const from = native.messages.length
    expect(cueProblems(await rig.press('confirm'))).toBeNull()
    expect(sentSince(native.messages, from).length).toBeGreaterThan(0)
  })

  it('设置 › 通用 › 语言：有名字，是一行选项（← → 换、到头碰壁），一下一个提示，焦点留在这一行', async () => {
    const native = stageFixture()
    native.envelope.catalog.settings = [...native.envelope.catalog.settings ?? [],
      { path: 'appearance.language', label: '语言', kind: 'choice', options: [{ value: 'system', label: '跟随系统' }, { value: 'zh-Hans', label: '中文' }, { value: 'en', label: 'English' }] }]
    const rig = await mountApp(native)
    await rig.open('设置', '通用')
    rig.mode()
    expect(unnamed()).toEqual([])
    const language = pageStops().find(element => /^语言/.test(accessibleName(element)))!
    expect(language).toBeTruthy()
    act(() => language.focus()); await rig.pad('down'); act(() => language.focus())
    for (const key of ['left', 'left', 'left'] as const) {
      expect(cueProblems(await rig.press(key))).toBeNull()
      expect(standing()).toBe(language)
    }
    expect(leftovers()).toEqual([])
  })

  it('外部窗口：手柄键盘的每个键、随手记保存面板的每个控件都有读屏名称；键盘按下的键有 aria-pressed', () => {
    const keyboard = render(<FloatingKeyboard />)
    const caps = [...keyboard.container.querySelectorAll<HTMLElement>('button')]
    expect(caps.length).toBeGreaterThan(50)
    expect(unnamed(caps)).toEqual([])
    act(() => { window.__dsKeyboard!.update({ open: true, shift: false, latched: [55], chinese: true, swapConfirm: false }) })
    expect(stateProblems(keyboard.container)).toEqual([])
    keyboard.unmount()
    const panel = render(<PanelForm review={{ stamp: '10:00', seconds: 5, title: '题', text: '', known: ['健康'], tags: [], repositories: [{ id: 'gh:ds', label: 'ds-control' }], target: '' }}
      text="正文" onText={() => undefined} addFiles={() => Promise.resolve(null)} post={() => Promise.resolve(null)} />)
    expect(unnamed([...panel.container.querySelectorAll<HTMLElement>(focusableSelector)])).toEqual([])
    expect(stateProblems(panel.container)).toEqual([])
  })
})
