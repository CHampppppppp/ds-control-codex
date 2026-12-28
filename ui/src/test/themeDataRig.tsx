// themeData.*.test.tsx 共用的夹具和动作。分成三个文件只为并行跑（vitest 按文件分工），不是三种测试。
import { act, cleanup, fireEvent, screen, within } from '@testing-library/react'
import { afterEach } from 'vitest'
import { t } from '../i18n'
import { mountApp, type PadRig } from './padRig'
import { applyTheme, connectNativeTheme, currentTheme, defaultPreset, setCurrentTheme, subscribeTheme, watchDegrade } from '../theme'
import { resetDegrade } from '../theme/degrade'
import { type OwnTheme, type ThemeBlock } from '../theme/stored'
import { themeNative } from '../theme/testing'

export const own: OwnTheme = { name: '桌面', shape: 'para', angle: 4, tex: 'flat', colors: { paper: '#ffffff', ink: '#111111', slab: '#2255ee', acid: '#ccff22', alert: '#ff4422' }, from: 'clearSky' }
export const settle = (ms = 40) => act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) })
// What main.tsx wires around the App: the theme on the root, the degrade marks, the theme told to native windows.
let unwire: Array<() => void> = []
export const wire = (client: PadRig['client']) => { applyTheme(currentTheme()); unwire.push(subscribeTheme(theme => applyTheme(theme)), watchDegrade(), connectNativeTheme(client)) }
afterEach(() => { cleanup(); for (const stop of unwire) stop(); unwire = []; resetDegrade(); setCurrentTheme(defaultPreset.theme, defaultPreset.id) })

export async function open(block: ThemeBlock = {}) {
  const native = themeNative(block); wire(native.client)
  const rig = await mountApp(native)
  await rig.open('工坊', '主题')
  return { native, rig }
}
export const bar = () => within(screen.getByRole('group', { name: t('theme.workshop.actions.label') }))
export const rack = () => within(screen.getByRole('group', { name: t('theme.workshop.rack.label') }))
export const press = async (name: string | RegExp) => { fireEvent.click(bar().getByRole('button', { name })); await settle() }
export const look = async (name: string) => { act(() => { fireEvent.focus(rack().getByRole('button', { name: new RegExp(`^${name}(?! \\d)`) })) }); await settle(5) }
export const title = () => bar().getByRole('heading').textContent
export const unsaved = () => bar().queryByText(t('theme.workshop.unsaved.label')) !== null
export const ownNames = () => [...document.querySelectorAll<HTMLElement>('.b-rack-item[data-theme-id^="mine-"]')].map(item => item.textContent ?? '')
export const row = (role: string) => document.querySelector<HTMLElement>(`.b-canvas-side .b-canvas-role[data-role="${role}"]`)!
export const openRow = async (role: string) => { act(() => { row(role).querySelector('details')!.open = true }); await settle(20) }
/** One candidate colour of a role, clicked (one step of the history). */
export const pick = async (role: string, preset: string) => { await openRow(role); fireEvent.click(within(row(role)).getByRole('radio', { name: preset })); await settle() }
/** Esc: the engine's first key of a session only shows the focus ring (spec 5.8), the next one gives up. */
export const escape = async (place: HTMLElement) => { for (let i = 0; i < 2 && place.querySelector('details')!.open; i++) { act(() => { fireEvent.keyDown(document.activeElement!, { key: 'Escape' }) }); await settle() } }
export const saved = (rig: PadRig) => rig.messages.filter(message => message.type === 'saveTheme').map(message => message.payload as { id: string; theme: OwnTheme | null })
export const answer = async (yes: boolean) => {
  const dialog = document.querySelector<HTMLElement>('dialog[open], [role="alertdialog"], [role="dialog"][aria-modal="true"]')!
  const buttons = [...dialog.querySelectorAll('button')], no = buttons.find(button => button.textContent?.includes(t('action.cancel.action')))!
  fireEvent.click(yes ? buttons.find(button => button !== no)! : no)
  await settle(250)
}
