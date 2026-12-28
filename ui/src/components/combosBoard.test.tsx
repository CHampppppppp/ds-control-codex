// ST-07 · 键位 › 组合键 站在和手柄同一块整幅板上（STAGE §4.1）：标签两列、手柄下的当前结果、同一个作用域分段（model.profile）。
// 标签按作用域分清：全局里 ◇N（另设了的 App 数），App 里 ◆ 另设、沿用的淡一级；一个键上几个组合时写个数。切作用域不动标签位置。
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { fixture } from '../test/setup'

vi.mock('./DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))
const { App } = await import('../App')

async function page() {
  const f = fixture()
  f.envelope.config.triggers = { ...f.envelope.config.triggers, 'double:cross': 'copy', 'double:circle': 'paste', 'hold:circle': 'cut' }
  f.envelope.config.apps = { 'com.cut': { triggers: { 'double:cross': 'cut' } } }
  const view = render(<App client={f.client} />)
  await act(async () => f.initial())
  fireEvent.click(screen.getByRole('tab', { name: '组合键' }))
  return { f, view }
}
// 手柄 stays mounted beside it: look inside the combos overview only.
const board = () => document.querySelector('[aria-label="组合键总览"]')!.closest<HTMLElement>('[data-layout="overview"]')!
const labelOf = (key: string) => board().querySelector<HTMLButtonElement>(`.b-keylabel[data-key="${key}"]`)!
const scopeSwitch = () => within(board()).getByRole('radiogroup', { name: '对照方案' })
const result = () => board().querySelector('.keys-result')!.textContent

describe('ST-07 键位 › 组合键: the board and the scope', () => {
  it('stands on the board as 手柄 does, with the result under the controller', async () => {
    const { f, view } = await page()
    expect(board().getAttribute('data-prototype')).toBe('board')
    expect(result()).toMatch(/组合键 \/ 全局/)
    view.unmount(); f.client.dispose()
  })

  it('Global marks the apps that set a combo their own; an app marks its own (◆) and quiets the inherited; places stay', async () => {
    const { f, view } = await page()
    expect(within(labelOf('cross')).getByRole('img', { name: '1 个 App 另设' })).toBeTruthy()
    expect(labelOf('circle').textContent, 'two combos on ○: how many').toContain('2 个组合')
    const places = () => [...board().querySelectorAll<HTMLElement>('.b-keylabel')].map(label => `${label.dataset.key}@${label.style.top}`)
    const before = places()
    fireEvent.focus(labelOf('cross'))
    fireEvent.click(within(scopeSwitch()).getByRole('radio', { name: 'com.cut' }))
    expect(within(labelOf('cross')).getByRole('img', { name: '此 App 另设' })).toBeTruthy()
    expect(labelOf('circle').hasAttribute('data-quiet'), '○ only inherits in com.cut').toBe(true)
    expect(result(), 'the same key (two combos on ✕), now from the app').toMatch(/✕ \/ 组合键 \/ com\.cut/)
    expect(places()).toEqual(before)
    expect(screen.getByRole('button', { name: /^方案：com\.cut/ }), 'one scope: the profile mark follows').toBeTruthy()
    view.unmount(); f.client.dispose()
  })
})
