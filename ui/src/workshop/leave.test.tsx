// TB-01 · Leaving Workshop: no question when nothing was changed (every tool opened, the 扳机 curve picked up and put
// back, see the 扳机 test), and when something was, the question names the tool that has it (「音圈改了没保存，放弃修改？」), every one of them.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { hapticFixture } from '../haptics/testing'
import { fixture, openTab } from '../test/setup'
import { Triggers } from '../triggers/Triggers'
import { useDSControl } from '../hooks/useDSControl'
import { WorkshopView } from './WorkshopView'
import { unsavedQuestion } from './unsaved'
import type { WorkshopTool } from './registry'
import type { DSControlModel } from '../hooks/useDSControl'
import { useEffect } from 'react'
import { t } from '../i18n'

vi.mock('../components/DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))
const { App } = await import('../App')

const settle = async (ms = 50) => { await act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) }) }
const toolTabs = () => [...document.querySelectorAll<HTMLElement>('[data-pad-sections] [role="tab"]')]
const toolTab = (name: string) => toolTabs().find(tab => tab.textContent === name)!

async function enterWorkshop() {
  const f = hapticFixture()
  render(<App client={f.client} />)
  await settle()
  openTab('工坊')
  await settle(400)
  return f
}

describe('TB-01: leaving Workshop', () => {
  it('asks nothing after every tool was opened and nothing changed', async () => {
    await enterWorkshop()
    expect(toolTabs().length).toBeGreaterThanOrEqual(4)
    for (const tab of toolTabs()) {
      fireEvent.click(tab); await settle(400)
    }
    openTab('设置')
    await settle()
    expect(screen.queryByText(/放弃修改/)).toBeNull()
    expect(document.querySelector('[role="tablist"][aria-label="配置分页"] [aria-selected="true"]')?.textContent).toBe('设置')
  })

  it('names 音圈 when only 音圈 was changed', async () => {
    await enterWorkshop()
    fireEvent.click(toolTab(t('workshop.tool.haptic.name'))); await settle(400)
    fireEvent.change(screen.getByRole('textbox', { name: t('haptics.studio.name.label') }), { target: { value: '敲门' } })
    await settle()
    openTab('设置')
    await settle()
    expect(screen.getByText(unsavedQuestion([t('workshop.tool.haptic.name')]))).toBeTruthy()
    expect(t('workshop.tool.haptic.name')).toBe('音圈')
    expect(unsavedQuestion(['音圈'])).toBe('音圈改了没保存，放弃修改？')
  })
})

describe('TB-01: 扳机 is unsaved only when it differs from what it opened', () => {
  // The repro: the curve picked up (✕ / ↩) and put back (○ / Esc) set a plain 「changed」 flag, so leaving Workshop asked.
  it('a grab put back is not a change; a moved point is, and moving it back is not', async () => {
    const f = fixture()
    const reported: boolean[] = []
    function Page() { const model = useDSControl(f.client); return <Triggers model={model} client={f.client} emit={() => undefined} changed={value => reported.push(value)} /> }
    const view = render(<Page />)
    await act(async () => f.initial())
    const curve = view.container.querySelector<HTMLElement>('.trigger-curve')!
    fireEvent.keyDown(curve, { key: 'Enter' }); fireEvent.keyDown(curve, { key: 'Escape' })
    await settle()
    expect(reported.at(-1)).toBe(false)
    fireEvent.keyDown(curve, { key: 'Enter' }); fireEvent.keyDown(curve, { key: 'ArrowUp' })
    await settle()
    expect(reported.at(-1)).toBe(true)
    fireEvent.keyDown(curve, { key: 'ArrowDown' })
    await settle()
    expect(reported.at(-1)).toBe(false)
  })
})

describe('TB-01: WorkshopView reports which tools are unsaved', () => {
  /** A tool that says it is unsaved (under its label, or a name of its own) as soon as it is shown. */
  function Body({ changed, dirty, name, label }: { changed: (dirty: boolean, name?: string) => void; dirty: boolean; name?: string; label: string }) {
    useEffect(() => { changed(dirty, name); return () => changed(false) }, [changed, dirty, name])
    return <p>{label}</p>
  }
  const tool = (id: string, label: string, order: number, dirty: boolean, name?: string): WorkshopTool => ({ id, label, order,
    render: ({ changed }) => <Body changed={changed} dirty={dirty} name={name} label={label} /> })

  it('lists every unsaved tool in the bar order, each under its own name', async () => {
    const onDirty = vi.fn()
    const tools = [tool('a', '语音剪辑', 1, true), tool('b', '扳机', 2, false), tool('c', '主题', 3, true, '主题「晴空 2」')]
    render(<WorkshopView model={{} as DSControlModel} tools={tools} onDirty={onDirty} />)
    await settle()
    expect(onDirty).toHaveBeenLastCalledWith(['语音剪辑', '主题「晴空 2」'])
    expect(unsavedQuestion(onDirty.mock.lastCall![0])).toBe('语音剪辑、主题「晴空 2」改了没保存，放弃修改？')
  })
})
