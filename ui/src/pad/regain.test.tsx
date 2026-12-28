// UI-0.6.1: no list, popover or page change leaves the controller without a focus. The walk in a real browser
// (`npm run checks`, rules/checks/walk.ts) goes through every page; here are the rules it rests on.
import { act, render } from '@testing-library/react'
import { useState } from 'react'
import { describe, expect, it } from 'vitest'
import { Button, Popover, Select } from '../blocks'
import { fixture } from '../test/setup'
import { PadProvider } from './PadLayer'
import type { PadKey } from './protocol'
import { place } from './testLayout'

const frames = () => act(async () => { for (let i = 0; i < 3; i++) await new Promise(resolve => requestAnimationFrame(resolve)) })
function driven(page: React.ReactNode) {
  const f = fixture(), view = render(<PadProvider client={f.client} shown>{page}</PadProvider>)
  act(() => f.client.receive({ version: 1, type: 'padMode', payload: { active: true, surface: 'window', swapConfirm: false } }))
  const press = async (...keys: PadKey[]) => { for (const key of keys) { act(() => f.client.receive({ version: 1, type: 'pad', payload: { key, repeat: false } })); await frames() } }
  /** One under the other, in the order of the page (jsdom lays nothing out). */
  const lay = () => { [...document.querySelectorAll<HTMLElement>('button, summary, [role="option"]')].forEach((element, i) => place(element, 0, i * 40, 200, 30)) }
  lay()
  return { ...view, press, lay, cues: () => f.messages.filter(message => message.type === 'padCue').map(message => message.payload.cue) }
}
const focused = () => document.activeElement?.getAttribute('aria-label') || document.activeElement?.textContent

describe('下拉（积木 Select）', () => {
  it('不能选的那几项走过去不停：高亮一直在，✕ 选得上', async () => {
    let chosen = ''
    const page = driven(<Select label="Agent" value="codex" onValueChange={value => { chosen = value }}>
      <option value="claude">Claude Code</option><option value="codex">Codex</option><option value="zcode" disabled>ZCode</option><option value="deepseek" disabled>DeepSeek</option><option value="other">别的</option>
    </Select>)
    page.getByRole('combobox').focus()
    await page.press('confirm'); page.lay()
    expect(focused()).toContain('Codex')
    await page.press('down')
    expect(focused()).toBe('别的')
    await page.press('down')
    expect(focused(), 'nothing below: a wall').toBe('别的'); expect(page.cues().at(-1)).toBe('wall')
    await page.press('confirm')
    expect(chosen).toBe('other'); expect(document.activeElement).toBe(page.getByRole('combobox'))
  })
})

describe('焦点不丢', () => {
  it('按下的按钮所在的一块换掉了：回到换出来的同一个按钮', async () => {
    const Page = () => { const [times, setTimes] = useState(0); return <><Button>前面</Button><div key={times}><Button onClick={() => { setTimes(times + 1); queueMicrotask(() => page.lay()) }}>换一块</Button><Button>旁边</Button></div></> }
    const page = driven(<Page />), before = page.getByText('换一块').closest('button')!
    before.focus()
    await page.press('confirm')
    expect(before.isConnected).toBe(false); expect(document.activeElement).toBe(page.getByText('换一块').closest('button'))
  })
  it('按下的那一行没了：到离它最近的一行；最后一行也没了，到页面里别的', async () => {
    const Page = () => { const [rows, setRows] = useState(['一', '二', '三']); return <><Button>添加</Button><div>{rows.map(row => <Button key={row} onClick={() => { setRows(rows.filter(other => other !== row)); queueMicrotask(() => page.lay()) }}>{row}</Button>)}</div></> }
    const page = driven(<Page />)
    page.getByText('二').closest('button')!.focus()
    await page.press('confirm'); expect(focused()).toBe('三')
    await page.press('confirm'); expect(focused()).toBe('一')
    await page.press('confirm'); expect(focused()).toBe('添加')
  })
  it('按下以后自己变灰的按钮留着焦点；又能按了，接着在它上面', async () => {
    let ready = (_: boolean) => {}
    const Page = () => { const [busy, setBusy] = useState(false); ready = setBusy; return <><Button disabled={busy} onClick={() => setBusy(true)}>保存</Button><Button>下一个</Button></> }
    const page = driven(<Page />), save = page.getByText('保存').closest('button')!
    save.focus()
    await page.press('confirm'); expect(save.disabled).toBe(true); expect(save.hasAttribute('data-pad-focus')).toBe(true)
    act(() => ready(false)); await frames(); expect(document.activeElement).toBe(save)
    await page.press('down'); expect(focused()).toBe('下一个')
  })
})

it('开着的浮层里，方向键走不到背后的页面；○ 收起它，回到打开它的那一行', async () => {
  const page = driven(<><Popover label="颜色" head="颜色"><Button>白</Button><Button>黑</Button></Popover><Button>背后</Button></>)
  const head = page.container.querySelector('summary')!
  head.focus()
  await page.press('confirm'); page.lay()
  await act(async () => { page.container.querySelector('details')!.dispatchEvent(new Event('toggle')) }); await frames()
  expect(focused()).toBe('白')
  await page.press('down', 'down'); expect(focused()).toBe('黑'); expect(page.cues().at(-1)).toBe('wall')
  await page.press('back'); expect(document.activeElement).toBe(head)
  await page.press('down'); expect(focused()).toBe('背后')
})

it('抽屉还在滑进来（里面的控件都在窗口外边）：方向键照它们彼此的位置走', async () => {
  const page = driven(<><Button>上</Button><Button>中</Button><Button>下</Button></>)
  ;['上', '中', '下'].forEach((name, i) => place(page.getByText(name).closest('button')!, window.innerWidth + 50, i * 40, 200, 30))
  page.getByText('上').closest('button')!.focus()
  await page.press('down'); expect(focused()).toBe('中')
})

describe('自己收键盘的一页（引导、AIDA）', () => {
  it('还没有焦点时，第一次 Esc 就交给它；手柄照常走', async () => {
    let escapes = 0
    const last = (event: KeyboardEvent) => { if (event.key === 'Escape' && !event.defaultPrevented) escapes++ }
    window.addEventListener('keydown', last)
    const page = driven(<div data-pad-keyboard="own"><Button>开始</Button><Button>跳过</Button></div>)
    document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }))
    window.removeEventListener('keydown', last)
    expect(escapes).toBe(1); expect(document.activeElement).toBe(document.body)
    await page.press('down'); expect(focused()).toBe('开始')
    await page.press('down'); expect(focused()).toBe('跳过')
  })
})
