// ST-02 (STAGE design.md §4.2, acceptance F2/V3): the ring already shows where a cell is, so the 「这一格」 row and the
// droplet editor write no direction the app adds (上, 右上 …): left the droplet's name under its folders, right what it is.
// A screen reader still hears the direction (the ring's cells, the row, the action picker's controls), and a droplet the
// player named 「右上」 stays 「右上」. Run over ST-00's wheel fixture: 8, 6 and 4 cells, an empty cell, three droplets
// named 复制, folders two deep and an App's own droplets.
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import type { WheelSlot } from '../core/wheel'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { WheelView } from './WheelView'
import { folderTrail, slotLabel, slotNames, spokenPath, visiblePath } from './wheels'

const copy = (name: string, symbol = 'copy') => ({ symbol, name, action: 'copy' })
const wheels = {
  main: { slots: 8, depth: 3, cells: {
    up: copy('复制'),
    upRight: { symbol: 'star', name: '右上', action: 'copy' },
    right: { symbol: 'folder', name: '常用', folder: {
      up: copy('复制', 'rocket'),
      right: { symbol: 'folder', name: '深一层', folder: { up: { symbol: 'zap', name: '撤销', action: 'copy' } } },
    } },
    down: { symbol: 'heart', name: '粘贴', action: 'copy' },
    left: copy('复制', 'flag'),
  } },
  media: { title: '媒体', open: 'gesture', slots: 4, cells: { up: copy('播放', 'rocket') } },
  six: { title: '六格', open: 'gesture', slots: 6, cells: { up: copy('一') } },
}
const app = 'com.example.editor'
const apps = { [app]: { wheels: { main: { cells: { down: { symbol: 'heart', name: '仅此 App', action: 'copy' } } } } } }

/** Every direction word the app could add (单字 included: 上 alone is a direction). */
const directions = /[上下左右]/
const visible = (element: Element) => { const shown = element.cloneNode(true) as Element; shown.querySelectorAll('.sr-only').forEach(node => node.remove()); return shown.textContent ?? '' }
/** What the editor is headed by: the drawer's title (the droplet's name) and the strip under it. */
const headOf = (drawer: Element) => ['.b-drawer-title', '.b-card-head'].map(part => visible(drawer.querySelector(part)!)).join(' ')

function mount(config: Partial<Config> = { wheels }) {
  const f = fixture()
  Object.assign(f.envelope.config, config)
  function Harness() { const model = useDSControl(f.client, async () => true); return model.envelope ? <WheelView model={model} client={f.client} /> : null }
  const view = render(<PadProvider client={f.client}><Harness /></PadProvider>)
  const slots = () => [...view.container.querySelectorAll<HTMLButtonElement>('.wheel-slot')]
  const slot = (place: WheelSlot) => view.container.querySelector<HTMLButtonElement>(`.wheel-slot[data-slot="${place}"]`)!
  /** The 「这一格」 row: the one whose title carries the spoken direction. */
  const row = () => { const name = view.container.querySelector('.b-opt-name .sr-only')!.closest('.b-opt-name')!; return { name, row: name.closest('[role="button"]')!, title: visible(name), value: name.closest('[role="button"]')!.querySelector('.b-opt-text')?.textContent ?? '' } }
  const focus = (place: WheelSlot) => act(() => { slot(place).focus() })
  return { f, view, slots, slot, row, focus, done: () => { view.unmount(); f.client.dispose() } }
}

describe('ST-02: what is written beside the ring carries no direction', () => {
  it('builds the visible path from folders and names only, and the spoken one with the direction', () => {
    const cells = wheels.main.cells as never
    expect(folderTrail(cells, ['right', 'right'])).toEqual(['常用', '深一层'])
    expect(visiblePath(['常用'], '复制')).toBe('常用 · 复制')
    expect(visiblePath([], undefined)).toBe(t('wheel.cell.empty.title'))
    expect(spokenPath(['常用'], 'up')).toBe(`常用 · ${slotNames.up}`)
    expect(slotLabel([], 'upRight', '右上')).toBe(t('wheel.slot.label', { slot: slotNames.upRight, name: '右上' }))
    expect(slotLabel(['常用'], 'down', undefined)).toBe(t('wheel.slot.empty.label', { slot: `常用 · ${slotNames.down}` }))
  })

  it('8 cells: each row is name | kind ›, an empty cell offers to add one, and the reader still hears where', async () => {
    const { f, slots, slot, row, focus, done } = mount()
    await act(async () => f.initial())
    expect(slots()).toHaveLength(8)
    for (const button of slots()) {
      const place = button.dataset.slot as WheelSlot, held = (wheels.main.cells as Record<string, { name: string } | undefined>)[place]
      focus(place)
      const shown = row()
      // Left: the droplet's own name, exactly as written; 「右上」 the player chose stays.
      expect(shown.title).toBe(held ? held.name : t('wheel.cell.empty.title'))
      if (held?.name !== '右上') expect(shown.title).not.toMatch(directions)
      // Right: what it is (or the way to add one), then ›.
      expect(shown.value).toBe(held ? t(place === 'right' ? 'wheel.kind.folder.name' : 'wheel.kind.action.name') : t('wheel.cell.add.action'))
      expect(shown.row.querySelector('.b-opt-go')).not.toBeNull()
      // Spoken: the ring's cell and the row both name the direction.
      expect(slot(place).getAttribute('aria-label')).toBe(slotLabel([], place, held?.name))
      expect(shown.name.querySelector('.sr-only')!.textContent).toBe(t('wheel.cell.where.label', { slot: slotNames[place] }))
    }
    done()
  })

  it('three droplets named 复制 differ only by the ring: the rows are the same, the spoken names are not', async () => {
    const { f, slot, row, focus, done } = mount()
    await act(async () => f.initial())
    const rows = (['up', 'left'] as const).map(place => { focus(place); return row().title })
    expect(rows).toEqual(['复制', '复制'])
    expect(slot('up').getAttribute('aria-label')).not.toBe(slot('left').getAttribute('aria-label'))
    done()
  })

  it('the empty cell\'s row opens the editor to add a droplet there', async () => {
    const { f, row, focus, done } = mount()
    await act(async () => f.initial())
    focus('downRight')
    act(() => { fireEvent.click(row().row) })
    const drawer = screen.getByRole('dialog')
    expect(within(drawer).getByRole('button', { name: t('action.add.action') })).toBeTruthy()
    // The head says the place is empty instead of where it is (and keeps its height: the hint line stays).
    const head = visible(drawer.querySelector('.b-card-head')!)
    expect(head).toContain(t('wheel.cell.empty.title')); expect(head).not.toMatch(directions)
    done()
  })

  it('the editor\'s head is the name (and folders), with no direction; its pickers still name the place for a reader', async () => {
    for (const place of ['up', 'upRight', 'down'] as const) {
      const { f, slot, done } = mount()
      await act(async () => f.initial())
      act(() => { fireEvent.click(slot(place)) })
      const drawer = screen.getByRole('dialog'), head = headOf(drawer)
      const name = (wheels.main.cells as Record<string, { name: string }>)[place].name
      expect(head).toContain(name)
      if (name !== '右上') expect(head).not.toMatch(directions)
      else expect(head.replace(name, '')).not.toMatch(directions)
      expect(drawer.querySelector(`[aria-label="${t('action.category.of.label', { name: slotNames[place] })}"]`)).not.toBeNull()
      done()
    }
  })

  it('nested folders: the row keeps the parent folders\' names, the reader hears them and the direction', async () => {
    const { f, slot, row, focus, done } = mount()
    await act(async () => f.initial())
    focus('right')
    act(() => { fireEvent.click(screen.getByRole('button', { name: t('wheel.folder.open.action') })) })
    focus('up')
    expect(row().title).toBe('常用 · 复制')
    focus('right')
    act(() => { fireEvent.click(screen.getByRole('button', { name: t('wheel.folder.open.action') })) })
    focus('up')
    expect(row().title).toBe('常用 · 深一层 · 撤销')
    expect(slot('up').getAttribute('aria-label')).toBe(t('wheel.slot.label', { slot: `常用 · 深一层 · ${slotNames.up}`, name: '撤销' }))
    act(() => { fireEvent.click(slot('up')) })
    const head = headOf(screen.getByRole('dialog'))
    expect(head).toContain('撤销'); expect(head).toContain(`常用 · 深一层 · ${t('wheel.kind.action.name')}`); expect(head).not.toMatch(directions)
    done()
  })

  it('4 and 6 cells: no direction in the row either', async () => {
    const { f, slots, row, focus, done } = mount()
    await act(async () => f.initial())
    for (const [title, count] of [['媒体', 4], ['六格', 6]] as const) {
      act(() => { fireEvent.click(screen.getByRole('tab', { name: title })) })
      expect(slots()).toHaveLength(count)
      for (const button of slots()) { focus(button.dataset.slot as WheelSlot); expect(row().title).not.toMatch(directions) }
    }
    done()
  })

  it('an App\'s droplets: Global\'s showing through say so, the App\'s own do not', async () => {
    const { f, row, focus, done } = mount({ wheels, apps } as Partial<Config>)
    await act(async () => f.initial())
    act(() => { fireEvent.click(screen.getByRole('button', { name: t('wheel.scope.current.label', { name: t('wheel.scope.global.name') }) })) })
    act(() => { fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: app })) })
    focus('up')
    expect(row()).toMatchObject({ title: '复制', value: `${t('wheel.kind.action.name')} · ${t('wheel.droplet.global.status')}` })
    focus('down')
    expect(row()).toMatchObject({ title: '仅此 App', value: t('wheel.kind.action.name') })
    done()
  })
})
