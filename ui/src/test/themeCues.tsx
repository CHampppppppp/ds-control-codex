// ST-05 · 主题页「一下一个提示」（ST-15 work.md §5 的退回单 R-01、R-02、R-03，input-spec §4），用共享夹具按手柄按出来。
import { act } from '@testing-library/react'
import { afterEach, describe, expect } from 'vitest'
import { partOf } from './parts'
import { defaultPreset, setCurrentTheme, type OwnTheme } from '../theme'
import { themeNative } from '../theme/testing'
import { accessibleName, mountApp, pageStops, standing, type PadRig } from './padRig'
import type { PadKey } from '../pad/protocol'

const own: OwnTheme = { name: '桌面', shape: 'para', angle: 4, tex: 'flat', colors: { paper: '#ffffff', ink: '#111111', slab: '#2255ee', acid: '#ccff22', alert: '#ff4422' } }

async function open(block: Parameters<typeof themeNative>[0] = { current: 'mine-1', mine: { 'mine-1': own } }) {
  const native = themeNative(block), rig = await mountApp(native)
  await rig.open('工坊', '主题'); rig.mode(); await rig.pad('down')
  return { native, rig }
}
/** Every cue of one press, the late ones too: a layer's toggle, the native reply and the status after it. */
async function cues(rig: PadRig, key: PadKey) {
  const from = rig.messages.length
  await rig.press(key)
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 80)) })
  return rig.messages.slice(from).filter(message => message.type === 'padCue').map(message => message.payload.cue)
}
const focus = (element: HTMLElement | undefined | null) => { if (!element) throw new Error('no such stop'); act(() => element.focus()); return element }
const stop = (name: string) => focus(pageStops().find(element => accessibleName(element).startsWith(name)))
const row = (role: string) => document.querySelector<HTMLElement>(`.b-canvas-side .b-canvas-role[data-role="${role}"]`)!
const value = (role: string) => row(role).querySelector('code')!.textContent
const undo = () => pageStops().find(element => accessibleName(element) === '撤销') as HTMLButtonElement

/** Which part (themeCues.N.test.tsx) each test runs in, in order: R-02 is as long as the rest. */
const plan = [1, 1, 1, 1, 2, 1, 1, 1]

export function runThemeCues(part: number) {
const it = partOf(plan, part)
afterEach(() => setCurrentTheme(defaultPreset.theme, defaultPreset.id))
describe('主题页一下一个提示', () => {
  it('ST-16：设置 › 通用切主题，重读后不重复发出 activate', async () => {
    const native = themeNative({ current: 'clearSky', mine: {} })
    const rig = await mountApp(native)
    await rig.open('设置', '通用')
    rig.mode()
    await rig.pad('down')
    focus(document.querySelector<HTMLElement>('[data-theme-id="nightFlight"]'))
    expect(await cues(rig, 'confirm')).toEqual(['activate'])
    expect(native.block()).toEqual({ current: 'nightFlight', mine: {} })
    native.failures.add('useTheme')
    focus(document.querySelector<HTMLElement>('[data-theme-id="grid"]'))
    expect(await cues(rig, 'confirm')).toEqual(['activate', 'deny'])
    expect(native.block()).toEqual({ current: 'nightFlight', mine: {} })
    rig.client.dispose()
  })

  it('R-01：打开五行里的任何一色只有 drawer-in，不写试色；收起只有 drawer-out', async () => {
    const { rig } = await open()
    // 五行是同一个件：头尾两行就够。
    for (const role of ['paper', 'alert']) {
      const before = value(role)
      focus(row(role).querySelector<HTMLElement>('summary'))
      expect(await cues(rig, 'confirm'), role).toEqual(['drawer-in'])
      expect(value(role), role).toBe(before)
      expect(await cues(rig, 'back'), role).toEqual(['drawer-out'])
      expect(value(role), role).toBe(before)
      expect(standing(), role).toBe(row(role).querySelector('summary'))
    }
    expect(undo().disabled).toBe(true)
    rig.client.dispose()
  })

  it('R-01：样章上的一件也一样；调一格一个 detent，留下、放弃、点候选色都是一个', async () => {
    const { rig } = await open()
    focus(document.querySelector<HTMLElement>('.b-canvas-spot[data-part="overview.switch"] summary'))
    expect(await cues(rig, 'confirm')).toEqual(['drawer-in'])
    expect(await cues(rig, 'back')).toEqual(['drawer-out'])

    focus(row('slab').querySelector<HTMLElement>('summary'))
    await cues(rig, 'confirm')
    expect(await cues(rig, 'confirm')).toEqual(['open'])          // 拿起色面
    expect(await cues(rig, 'left')).toEqual(['detent'])
    expect(await cues(rig, 'confirm')).toEqual(['drawer-out'])    // 留下并关
    expect(value('slab')).not.toBe(own.colors.slab.toUpperCase())
    expect(undo().disabled).toBe(false)

    const kept = value('slab')
    await cues(rig, 'confirm'); await cues(rig, 'confirm'); await cues(rig, 'left')
    expect(await cues(rig, 'back')).toEqual(['drawer-out'])       // 放弃
    expect(value('slab')).toBe(kept)
    rig.client.dispose()
  })

  it('手柄走到一个候选色上（已经试穿）再按 ✕：留下并关上，记一步', async () => {
    const { rig } = await open()
    focus(row('acid').querySelector<HTMLElement>('summary'))
    await cues(rig, 'confirm')
    focus([...row('acid').querySelectorAll<HTMLElement>('.b-swatches [role="radio"]')].find(swatch => swatch.getAttribute('aria-label') === '酸雨'))
    expect(value('acid')).toBe('#4A2BFF')
    expect(await cues(rig, 'confirm')).toEqual(['drawer-out'])
    expect(row('acid').querySelector('details')!.open).toBe(false)
    expect(standing()).toBe(row('acid').querySelector('summary'))
    expect(value('acid')).toBe('#4A2BFF')
    expect(undo().disabled).toBe(false)
    rig.client.dispose()
  })

  it('R-02：改过以后「用这套」「保存」、手柄 □ 都只有一个 activate；失败时后面是 deny', async () => {
    const { native, rig } = await open()
    const change = async () => { stop('斜度'); await rig.pad('right') }
    await change()
    stop('用这套')
    expect(await cues(rig, 'confirm')).toEqual(['activate'])
    expect(native.writes().map(message => message.type)).toEqual(['saveTheme', 'useTheme'])
    await change()
    stop('保存')
    expect(await cues(rig, 'confirm')).toEqual(['activate'])
    // 换一套已经存好的（预设）：原生回来的状态也不再多响一次。
    stop('夜航'); stop('用这套')
    expect(await cues(rig, 'confirm')).toEqual(['activate'])
    expect(native.block().current).toBe('nightFlight')
    // □：引擎自己不出声，页面出一个。
    stop('桌面'); await change()
    const from = rig.messages.length
    await act(async () => { rig.client.receive({ version: 1, type: 'padButton', payload: { button: 'square' } }); await new Promise(resolve => setTimeout(resolve, 80)) })
    expect(rig.messages.slice(from).filter(message => message.type === 'padCue').map(message => message.payload.cue)).toEqual(['activate'])
    await change()
    native.failures.add('saveTheme')
    stop('保存')
    expect(await cues(rig, 'confirm')).toEqual(['activate', 'deny'])
    rig.client.dispose()
  })

  it('别处换主题（dsctl、撤销）照旧响一次', async () => {
    const { native, rig } = await open()
    const from = rig.messages.length
    native.write(theme => { theme.current = 'grid' })
    await act(async () => { await new Promise(resolve => setTimeout(resolve, 80)) })
    expect(rig.messages.slice(from).filter(message => message.type === 'padCue').map(message => message.payload.cue)).toEqual(['activate'])
    rig.client.dispose()
  })

  it('R-03：看着预设按重命名只有一个 open，和自己的一套一样；名字框打开着', async () => {
    const { rig } = await open()
    stop('重命名')
    const mine = await cues(rig, 'confirm')
    // 引擎的通用提示后面同一任务里跟一个 open（input-spec §4 第 4 条）。
    expect(mine).toEqual(['activate', 'open'])
    await cues(rig, 'confirm')
    stop('夜航'); stop('重命名')
    const preset = await cues(rig, 'confirm')
    expect(preset).toEqual(mine)
    expect((document.activeElement as HTMLInputElement).value).toBe('夜航 2')
    rig.client.dispose()
  })

  it('新的一套、复制一套、随机一套各一个', async () => {
    const { rig } = await open()
    for (const [name, cue] of [['新的一套', 'open'], ['复制一套', 'open'], ['随机一套', 'theme-roll']]) {
      stop(name)
      expect(await cues(rig, 'confirm'), name).toEqual([cue])
    }
    rig.client.dispose()
  })
})
}
