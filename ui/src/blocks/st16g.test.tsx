// ST-16G: the interaction faults the ST-16F and ST-16D audits found, each held by what the player does.
import { afterEach, describe, expect, it, vi } from 'vitest'
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { fixture } from '../test/setup'
import { PadProvider } from '../pad/PadLayer'
import { CompareButton } from './themeCanvas'
import { ColorSpectrum } from './colorSpectrum'
import { IconButton, Popover } from '.'
import { TopBar } from '../components/TopBar'
import type { DSControlModel } from '../hooks/useDSControl'

afterEach(cleanup)
const pad = (children: React.ReactNode) => render(<PadProvider client={fixture().client}>{children}</PadProvider>)
const frame = () => act(() => new Promise<void>(done => requestAnimationFrame(() => done())))

describe('ST-16G · 鼠标', () => {
  it('F-24: names an icon button the controller skips, and takes the name away with the mouse', () => {
    pad(<main><span data-pad-skip=""><IconButton label="剪刀" icon={<i />} /></span><p>别处</p></main>)
    fireEvent.mouseMove(screen.getByRole('button', { name: '剪刀' }), { screenX: 5, screenY: 5 })
    expect(document.querySelector('.b-icon-tip')?.textContent).toBe('剪刀')
    expect(document.querySelector('[data-pad-focus]')).toBeNull()
    fireEvent.mouseMove(screen.getByText('别处'), { screenX: 9, screenY: 9 })
    expect(document.querySelector('.b-icon-tip')).toBeNull()
  })

  it('D-02, D-05: a clicked button has the focus where the browser gives none (WebKit); a press by code takes nothing', () => {
    pad(<main><button type="button">随机一套</button><button type="button">别的</button></main>)
    const button = screen.getByText('随机一套')
    fireEvent.click(screen.getByText('别的'), { detail: 0 })
    expect(document.activeElement).toBe(document.body)
    fireEvent.click(button, { detail: 1 })
    expect(document.activeElement).toBe(button)
    // A click that put the focus somewhere itself keeps it there.
    fireEvent.click(screen.getByText('别的'), { detail: 1 })
    expect(document.activeElement).toBe(button)
  })

  it('D-06: a click outside a popover closes it and the focus is back on its head a frame later, unless it was on another control', async () => {
    pad(<main><Popover label="外观" head="手柄外观"><button type="button">白</button></Popover><p>空处</p><button type="button">别的</button></main>)
    const details = screen.getByText('手柄外观').closest('details')!, summary = details.querySelector('summary')!
    const open = async () => { act(() => { details.open = true; fireEvent(details, new Event('toggle')) }); await frame() }
    await open()
    fireEvent.pointerDown(screen.getByText('空处'));
    (document.activeElement as HTMLElement).blur()   // what the browser does with the mousedown that follows
    await frame()
    expect(details.open).toBe(false)
    expect(document.activeElement).toBe(summary)
    await open()
    fireEvent.pointerDown(screen.getByText('别的'));
    (document.activeElement as HTMLElement).blur()
    await frame()
    expect(document.activeElement).toBe(document.body)
  })
})

describe('ST-16G · 工坊 › 主题', () => {
  it('D-01: a grey 「按住对照」 takes no press', () => {
    const onHold = vi.fn()
    render(<CompareButton label="按住对照" release="松开" on={false} disabled onHold={onHold} />)
    fireEvent.pointerDown(screen.getByRole('button'), { button: 0 })
    expect(onHold).not.toHaveBeenCalled()
  })

  it('D-04, D-07: the guard\'s note keeps its place while it is silent, and the reading does not repeat the value', () => {
    const spectrum = (note: string | null | undefined) => <ColorSpectrum label="警示" value="#ff4b26" start="#ff4b26" colors={[]} note={note} onChange={() => {}} onPick={() => {}} onDone={() => {}} />
    const { container, rerender } = render(spectrum(null))
    expect(container.querySelector('.b-spectrum-note[data-none]')).toBeTruthy()
    rerender(spectrum('太淡'))
    expect(container.querySelector('.b-spectrum-note:not([data-none])')?.textContent).toBe('太淡')
    rerender(spectrum(undefined))
    expect(container.querySelector('.b-spectrum-note')).toBeNull()
    expect(container.querySelector('.b-spectrum-reading')?.textContent).not.toContain('#')
  })
})

describe('ST-16G · 页眉', () => {
  it('F-02: gives up its words one step at a time until it fits, and takes them back', async () => {
    const f = fixture()
    let room = 0
    // jsdom has no layout: the bar needs 300 with every word, 100 less without the status words, 100 less again without 「刷新连接」.
    const wide = vi.spyOn(HTMLElement.prototype, 'scrollWidth', 'get').mockImplementation(function (this: HTMLElement) { return 300 - 100 * Math.min(2, Number(this.dataset.tight ?? 0)) })
    const own = vi.spyOn(HTMLElement.prototype, 'clientWidth', 'get').mockImplementation(() => room)
    try {
      const model = { snapshot: { ...f.snapshot, connection: { state: 'notDetected', transport: null, deviceName: null, hidCount: 0 }, battery: null }, busy: false, refresh: vi.fn() } as unknown as DSControlModel
      const { container } = render(<TopBar model={model} />)
      const bar = container.querySelector<HTMLElement>('.tb-main')!, at = (width: number) => { room = width; fireEvent(window, new Event('resize')); return bar.dataset.tight }
      expect([at(300), at(200), at(100), at(50), at(400)]).toEqual([undefined, '1', '2', '5', undefined])
      // The words stay in the page for assistive technology, and as the name on hover.
      expect(container.querySelector<HTMLElement>('.pad-item')!.title).toBe(container.querySelector('.tb-words')!.textContent)
    } finally { wide.mockRestore(); own.mockRestore() }
  })

  it('gives up its words before the App\'s name: charging in the default window kept the name out', () => {
    const f = fixture()
    let needs = 1   // the step at which the name has room
    const box = vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockImplementation(function (this: HTMLElement) {
      const wrapped = this.tagName === 'B' && Number(this.closest<HTMLElement>('.tb-main')?.dataset.tight ?? 0) < needs
      return new DOMRect(0, wrapped ? 26 : 0, 100, 26)
    })
    const width = window.innerWidth
    try {
      const model = { snapshot: { ...f.snapshot, battery: { level: 100, charging: true } }, busy: false, refresh: vi.fn() } as unknown as DSControlModel
      const { container } = render(<TopBar model={model} />)
      const at = (inner: number, step: number) => { needs = step; window.innerWidth = inner; fireEvent(window, new Event('resize')); return container.querySelector<HTMLElement>('.tb-main')!.dataset.tight }
      expect(at(1180, 1)).toBe('1')
      expect(at(1180, 0)).toBeUndefined()
      expect(at(1180, 9), 'no step makes room: nothing is given up for it').toBeUndefined()
      expect(at(960, 1), 'a window that does not show the name').toBeUndefined()
    } finally { box.mockRestore(); window.innerWidth = width }
  })
})
