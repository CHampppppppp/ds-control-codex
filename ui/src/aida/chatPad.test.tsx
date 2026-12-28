// UI-0.6.1: AIDA's window with the controller only. Where the directions lead is walked in the browser (`npm run checks --
// --walk`, 「AIDA」); here is what each key says to the window, and that one press gives one event of the voice coils.
import { act, render } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { Chat, type AidaState } from './Chat'
import { place } from '../pad/testLayout'
import { t } from '../i18n'
import type { PadKey } from '../contracts'

vi.mock('./Companion', () => ({ Companion: () => null }))   // the 3D controller

const state: AidaState = { open: true, shell: '#ffffff', name: '改会议时间', lines: [{ me: false, text: '好了', failed: '' }], doing: '', writing: '', mood: '', copied: -1,
  chats: [{ id: 'a', name: '改会议时间', current: true }, { id: 'b', name: '灯条', current: false }], agent: 'codex', agents: ['claude', 'codex'] }

function open() {
  const host = window as unknown as { __dsControl?: { receive(message: unknown): void }; __dsAida?: { update(state: AidaState): void; focus(): void } }
  host.__dsControl = { receive: () => undefined }
  const posted: { type: string; text?: string; payload?: { cue?: string } }[] = []
  const view = render(<Chat post={message => { posted.push(message as typeof posted[number]); return Promise.resolve(null) }} />)
  const update = (more: Partial<AidaState>) => act(() => host.__dsAida!.update({ ...state, ...more }))
  update({}); act(() => host.__dsAida!.focus())
  const layout = () => {
    let top = 0
    for (const element of document.querySelectorAll<HTMLElement>('summary, button, textarea, input')) place(element, 20, top += 40, 200, 30)
    for (const element of document.querySelectorAll<HTMLElement>('[data-pad-page], [data-pad-layer]')) place(element, 0, 0, 400, 1000)
  }
  const send = (type: string, payload: object) => act(() => host.__dsControl!.receive({ version: 1, type, payload }))
  send('padMode', { active: true, surface: 'aida', swapConfirm: false })
  /** What the page said to the window for this press; `~`: the voice-coil events it asked for (a menu's comes with its `toggle`). */
  const press = async (key: PadKey) => { posted.length = 0; layout(); send('pad', { key, repeat: false }); await act(() => new Promise(done => setTimeout(done, 5))); return posted.flatMap(({ type, text, payload }) => type === 'padFocus' ? [] : [type === 'padCue' ? `~${payload!.cue}` : text === undefined ? type : `${type} ${text}`]) }
  const box = view.container.querySelector('textarea')!
  const type = (text: string) => act(() => { Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(box, text); box.dispatchEvent(new Event('input', { bubbles: true })) })
  const focused = () => { const at = document.activeElement!; return at === box ? 'box' : at.getAttribute('aria-label') ?? at.textContent }
  return { press, type, focused, box, update, menu: () => view.container.querySelector('details')!.open }
}
afterEach(() => { delete (window as { __dsControl?: unknown }).__dsControl })

describe('AIDA with the controller (UI-0.6.1)', () => {
  it('sends with ✕, stops and goes away with ○, each with the window’s own event', async () => {
    const page = open()
    expect(await page.press('confirm')).toEqual(['~deny'])
    page.type('把灯条换成橙色')
    expect(await page.press('confirm')).toEqual(['send 把灯条换成橙色'])
    expect(page.box.value).toBe('')
    expect(await page.press('back')).toEqual(['close'])
    page.update({ doing: 'thinking' })
    expect(await page.press('back')).toEqual(['~close', 'stop'])
  })

  it('opens the menu with Options and changes the Agent or starts a new chat in it', async () => {
    const page = open(), change = t('aida.agent.switch.action', { agent: 'Claude Code' })
    expect(await page.press('options')).toEqual(['~drawer-in'])
    expect(page.focused()).toBe(t('aida.chat.new.label'))
    await page.press('down'); expect(page.focused()).toBe(change)
    expect(await page.press('confirm')).toEqual(['agent claude', '~drawer-out'])
    expect([page.menu(), page.focused()]).toEqual([false, 'box'])
    await page.press('options')
    expect(await page.press('confirm')).toEqual(['new', '~drawer-out'])
    // ○ closes it and is not the ○ that puts the window away.
    await page.press('options')
    expect(await page.press('back')).toEqual(['~drawer-out'])
    expect(page.menu()).toBe(false)
  })

  it('goes from the box to the answers and back, and copies with one event', async () => {
    const page = open()
    vi.stubGlobal('navigator', Object.assign(Object.create(navigator), { clipboard: { writeText: async () => undefined } }))
    await page.press('up'); expect(page.focused()).toBe(t('action.copy.action'))
    expect(await page.press('confirm')).toEqual(['copied'])
    expect(page.focused()).toBe('box')
    await page.press('up'); await page.press('back'); expect(page.focused()).toBe('box')
    vi.unstubAllGlobals()
  })
})
