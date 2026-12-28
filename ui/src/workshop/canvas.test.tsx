// ST-10 · 工坊外壳与语音剪辑的编辑画布. The voice editor is one canvas page (head on the paper, the track as the canvas,
// tools and one row of actions under it); every clip tool stays; each tool reports its own state; a request's purpose
// is said only on its own tool; the six tools are all registered. The edge cases of the card's acceptance: several
// pieces, a selection too short to be one, out-of-range edits, zoom, undo, a failed save, no microphone permission,
// unsaved work across tools and leaving Workshop.
import { useEffect } from 'react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { VoiceEditor, refused, tool as voiceTool } from './tools/voice'
import { WorkshopView, toolStatus, type WorkshopToolStatus } from './WorkshopView'
import { BridgeProvider } from './bridge'
import { source, workshopFixture } from './testing'
import { keep, length, move, remove, split, trim } from './parts/edit'
import { workshopTools, type WorkshopTool } from './registry'
import { unsavedQuestion } from './unsaved'
import { openTab } from '../test/setup'
import type { DSControlModel } from '../hooks/useDSControl'
import { t } from '../i18n'

vi.mock('../components/DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))

afterEach(() => { vi.useRealTimers() })
const settle = async (ms = 20) => { await act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) }) }
const button = (name: string) => screen.getByRole('button', { name })

function voice(options: { denied?: boolean } = {}) {
  const fixture = workshopFixture()
  if (options.denied) fixture.snapshot.permissions = { ...fixture.snapshot.permissions, microphone: 'denied' }
  const model = { envelope: fixture.envelope, snapshot: fixture.snapshot, confirmDiscard: async () => true } as unknown as DSControlModel
  const emit = vi.fn(), reported: boolean[] = []
  const view = render(<VoiceEditor model={model} client={fixture.client} intent={null} emit={emit} done={async () => undefined} changed={value => reported.push(value)} />)
  return { fixture, emit, reported, view }
}

describe('ST-10: 语音剪辑 is the edit canvas', () => {
  it('head on the paper, the track on the canvas, tools and one action row under it; no slab', async () => {
    const { view } = voice()
    await settle()
    const page = view.container.querySelector<HTMLElement>('[data-layout="canvas"]')!
    expect(page).toBeTruthy()
    expect(page.getAttribute('aria-label')).toBe(t('workshop.tool.voice.name'))
    const canvas = page.querySelector('.b-editcanvas')!
    expect(canvas.getAttribute('data-surface')).toBe('slab')
    expect(canvas.querySelector('.workshop-audio-track')).toBeTruthy()
    const foot = page.querySelector('.b-editcanvas-foot')!
    // Every clip tool is still there: new, import, record, where it plays, the name, which reminder, precise times, save.
    for (const name of [t('voice.new.action'), t('voice.import.action'), t('voice.record.action'), t('voice.selection.reset.action'), t('action.save.action')]) {
      expect(within(foot as HTMLElement).getByRole('button', { name })).toBeTruthy()
    }
    for (const name of [t('voice.output.label'), t('voice.bind.label')]) expect(within(foot as HTMLElement).getByRole('combobox', { name })).toBeTruthy()
    expect(within(foot as HTMLElement).getByRole('textbox', { name: t('voice.name.label') })).toBeTruthy()
    expect(foot.querySelector('.b-action-row[data-spread]')).toBeTruthy()
    expect(voiceTool.slab).toBeTypeOf('function')
  })
})

describe('ST-10: editing on the canvas', () => {
  it('several pieces: two imports make two pieces, the reading is their sum; over the limit blocks save and cues once', async () => {
    const { fixture, emit } = voice()
    await settle()
    fireEvent.click(button(t('voice.import.action'))); await settle()
    fixture.state.imported = [source('second', 5)]
    fireEvent.click(button(t('voice.import.action'))); await settle()
    expect(screen.getByText(t('track.status.total.status', { count: 2, time: '00:45.00' }), { exact: false })).toBeTruthy()
    expect(emit.mock.calls.filter(([event]) => event === 'too-long')).toHaveLength(1)
    expect(screen.getByText(t('voice.length.over.status', { length: '45.0 秒', limit: 20, over: '25.0 秒' }))).toBeTruthy()
    expect((button(t('action.save.action')) as HTMLButtonElement).disabled).toBe(true)
  })

  it('a selection shorter than a piece is no selection: the reading stays the total and reset is off', async () => {
    const { view } = voice()
    await settle()
    fireEvent.click(button(t('voice.import.action'))); await settle()
    const reading = () => view.container.querySelector('.b-slab-panel-reading')!.textContent
    expect(reading()).toBe(t('voice.length.reading.label', { length: '40.0 秒', limit: 20 }))
    expect((button(t('voice.selection.reset.action')) as HTMLButtonElement).disabled).toBe(true)
    // Select all: the reading becomes the selection, the total moves to the hint.
    fireEvent.click(button(t('track.selectAll.label'))); await settle()
    expect(reading()).toBe(t('voice.selected.reading.label', { length: '40.0 秒' }))
    expect(view.container.querySelector('.b-editcanvas-hint')!.textContent).toBe(t('voice.length.reading.label', { length: '40.0 秒', limit: 20 }))
    fireEvent.click(button(t('voice.selection.reset.action'))); await settle()
    expect(reading()).toBe(t('voice.length.reading.label', { length: '40.0 秒', limit: 20 }))
  })

  it('pure edits: a too-short or out-of-range cut, keep, trim or move changes nothing', () => {
    const list = [{ source: 'a', start: 0, end: 3 }, { source: 'b', start: 1, end: 2 }]
    expect(split(list, -1)).toBe(list)
    expect(split(list, 0.005)).toBe(list)
    expect(split(list, 4)).toBe(list)
    expect(remove(list, 1, 1.005)).toBe(list)
    expect(remove(list, 1.005, 1)).toBe(list)
    expect(length(keep(list, -5, 50))).toBeCloseTo(4)
    expect(trim(list, 5, 0, 1)).toBe(list)
    expect(trim(list, 0, 0, 0.005)).toBe(list)
    expect(move(list, 0, 9)).toBe(list)
    expect(move(list, -1, 0)).toBe(list)
  })

  it('zoom: in doubles, out is off at 100%, fit puts it back', async () => {
    voice()
    await settle()
    fireEvent.click(button(t('voice.import.action'))); await settle()
    expect((button(t('track.zoomOut.label')) as HTMLButtonElement).disabled).toBe(true)
    fireEvent.click(button(t('track.zoomIn.label'))); fireEvent.click(button(t('track.zoomIn.label')))
    expect(screen.getByText('400%')).toBeTruthy()
    fireEvent.click(button(t('track.fit.label')))
    expect(screen.getByText('100%')).toBeTruthy()
  })

  it('undo and redo walk the edits; the tool stays unsaved after undo (the saved file differs from what is open)', async () => {
    const { emit, reported } = voice()
    await settle()
    fireEvent.click(button(t('voice.import.action'))); await settle()
    fireEvent.click(button(t('voice.import.action'))); await settle()
    expect((button(t('undo.action')) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.click(button(t('undo.action'))); await settle()
    expect(emit).toHaveBeenCalledWith('undo')
    expect(screen.getByText(t('track.status.total.status', { count: 1, time: '00:40.00' }), { exact: false })).toBeTruthy()
    fireEvent.click(button(t('track.redo.action'))); await settle()
    expect(reported.at(-1)).toBe(true)
  })

  it('a failed save says what happened, plays the failure cue and keeps the work unsaved', async () => {
    const { fixture, emit, reported } = voice()
    await settle()
    fixture.state.imported = [source('short', 3)]
    fireEvent.click(button(t('voice.import.action'))); await settle()
    fireEvent.change(screen.getByRole('textbox', { name: t('voice.name.label') }), { target: { value: '喝水' } }); await settle()
    fixture.failures.add('workshopSave')
    fireEvent.click(button(t('action.save.action'))); await settle()
    expect(screen.getByText('操作失败')).toBeTruthy()
    expect(emit).toHaveBeenCalledWith('save-failed')
    expect(emit).not.toHaveBeenCalledWith('saved')
    expect(reported.at(-1)).toBe(true)
  })

  it('no microphone permission: recording does not start, the page says where to allow it, with the refusal cue', async () => {
    const { fixture, emit, reported } = voice({ denied: true })
    await settle()
    expect(refused(fixture as unknown as DSControlModel)).toBe(true)
    fireEvent.click(button(t('voice.record.action'))); await settle()
    expect(fixture.messages.some(message => message.type === 'workshopRecord')).toBe(false)
    expect(screen.getByText(t('sound.stop.line.error', { what: t('sound.stop.recording.name'), why: t('sound.stop.permission.hint') }))).toBeTruthy()
    expect(emit).toHaveBeenCalledWith('save-failed')
    expect(emit).not.toHaveBeenCalledWith('record-start')
    expect(reported.every(value => value === false)).toBe(true)
  })

  it('the App refusing to start a recording is a failure too: said, cued, not recording', async () => {
    const { fixture, emit } = voice()
    await settle()
    fixture.failures.add('workshopRecord')
    fireEvent.click(button(t('voice.record.action'))); await settle()
    expect(screen.getByText('操作失败')).toBeTruthy()
    expect(emit).toHaveBeenCalledWith('save-failed')
    expect(button(t('voice.record.action'))).toBeTruthy()
  })
})

describe('ST-10: the shell — each tool its own state', () => {
  /** A stand-in 主题 that reports unsaved under its own name while `dirty`. */
  function Theme({ changed, dirty }: { changed: (dirty: boolean, name?: string) => void; dirty: boolean }) {
    useEffect(() => { changed(dirty, dirty ? '主题「晴空 2」' : undefined); return () => changed(false) }, [changed, dirty])
    return <p>主题样章</p>
  }
  const theme = (dirty: boolean): WorkshopTool => ({ id: 'theme', label: t('workshop.tool.theme.name'), order: 50, slab: null, render: ({ changed }) => <Theme changed={changed} dirty={dirty} /> })

  function shell(tools: WorkshopTool[], request: Parameters<typeof WorkshopView>[0]['request'] = null) {
    const fixture = workshopFixture()
    const model = { envelope: fixture.envelope, snapshot: fixture.snapshot, confirmDiscard: async () => true } as unknown as DSControlModel
    const onDirty = vi.fn(), onStatus = vi.fn<(status: WorkshopToolStatus[]) => void>()
    render(<BridgeProvider client={fixture.client}><WorkshopView model={model} tools={tools} request={request} onDirty={onDirty} onStatus={onStatus} /></BridgeProvider>)
    return { fixture, onDirty, onStatus }
  }
  const tab = (name: string) => [...document.querySelectorAll<HTMLElement>('[data-pad-sections] [role="tab"]')].find(item => item.textContent === name)!

  it('主题 unsaved alone: only 主题 is named, nothing about the voice', async () => {
    const { onDirty, onStatus } = shell([voiceTool, theme(true)])
    await settle(50)
    expect(onDirty).toHaveBeenLastCalledWith(['主题「晴空 2」'])
    const status = onStatus.mock.lastCall![0]
    expect(status.map(item => [item.id, item.dirty])).toEqual([['voice', false], ['theme', true]])
    expect(unsavedQuestion(onDirty.mock.lastCall![0])).not.toContain(t('workshop.tool.voice.name'))
  })

  it('unsaved voice survives going to another tool and back, without a question; both are reported apart', async () => {
    const { onDirty, onStatus } = shell([voiceTool, theme(false)])
    await settle(50)
    fireEvent.click(button(t('voice.import.action'))); await settle()
    expect(onDirty).toHaveBeenLastCalledWith([t('workshop.tool.voice.name')])
    fireEvent.click(tab(t('workshop.tool.theme.name'))); await settle()
    expect(screen.queryByText(/放弃修改/)).toBeNull()
    expect(onStatus.mock.lastCall![0].find(item => item.shown)!.id).toBe('theme')
    fireEvent.click(tab(t('workshop.tool.voice.name'))); await settle()
    expect(screen.getByText(t('track.status.total.status', { count: 1, time: '00:40.00' }), { exact: false })).toBeTruthy()
    expect(onDirty).toHaveBeenLastCalledWith([t('workshop.tool.voice.name')])
  })

  it("a request's purpose is said on its own tool only; the way back is on every tool", async () => {
    shell([voiceTool, theme(false)], { tool: 'voice', purpose: '做好后加进提醒「喝水」', name: '喝水' })
    await settle(50)
    expect(screen.getByText('做好后加进提醒「喝水」')).toBeTruthy()
    fireEvent.click(tab(t('workshop.tool.theme.name'))); await settle()
    expect(screen.queryByText('做好后加进提醒「喝水」')).toBeNull()
    expect(button(t('workshop.back.action'))).toBeTruthy()
  })

  it('toolStatus: in bar order, each its own', () => {
    const tools = [voiceTool, theme(false)]
    expect(toolStatus(tools, new Map([['theme', '主题「晴空 2」']]), t('workshop.tool.theme.name'), { tool: 'voice' })).toEqual([
      { id: 'voice', label: t('workshop.tool.voice.name'), dirty: false, said: null, shown: false, requested: true },
      { id: 'theme', label: t('workshop.tool.theme.name'), dirty: true, said: '主题「晴空 2」', shown: true, requested: false },
    ])
  })
})

describe('ST-10: the six tools and leaving Workshop', () => {
  it('all six tools are registered, in their order', () => {
    expect(workshopTools.map(item => item.id)).toEqual(['voice', 'haptic', 'trigger', 'light', 'filter', 'theme'])
  })

  it('leaving with an unsaved voice asks, naming 语音剪辑', async () => {
    const fixture = workshopFixture()
    const { App } = await import('../App')
    render(<App client={fixture.client} />)
    await settle(80)
    openTab('工坊'); await settle(300)
    fireEvent.click(button(t('voice.import.action'))); await settle(80)
    openTab('设置'); await settle(80)
    expect(screen.getByText(unsavedQuestion([t('workshop.tool.voice.name')]))).toBeTruthy()
  })
})
