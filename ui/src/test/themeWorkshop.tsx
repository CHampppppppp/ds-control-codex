// R3-08 · 工坊 › 主题 (FIX-1207 · 9: one interactive sample page, every element coloured on it): looking and wearing are apart;
// sharing as before (TASTE-603), through the guards.
// TB-03 (design.md §3.14): the bar of real actions; nothing is stored until 保存 (a preset's change is an unsaved
// 「晴空 2」, 新的一套 / 随机 / a pasted theme are unsaved, a second roll replaces the first); 用这套 saves first; one history
// per theme (⌘Z / ⇧⌘Z, the two round buttons); 「在用」「没存」 after the names; Workshop is told while anything is unsaved.
// ST-03 (STAGE §3.2): the bar on the paper with 「随机一套」 always in it; four scenes over one draft; the five colours, the
// lean and the texture in the palette column; the rack a shelf of 微缩样章 in two groups with 「新的一套」 pinned.
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect } from 'vitest'
import { partOf } from './parts'
import { BridgeClient } from '../bridge'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { pageKeys } from '../pad/controls'
import { adjustEvent } from '../blocks'
import { fixture } from './setup'
import { t } from '../i18n'
import { ALERT_FLOOR, contrast, currentTheme, currentThemeId, defaultPreset, encodeTheme, guardReadings, presets, setCurrentTheme } from '../theme'
import { storedTheme, type OwnTheme, type ThemeBlock } from '../theme/stored'
import { copyName, guardNote, MAX_MINE, sameTheme, STEP_GAP, ThemeWorkshop } from '../theme/ThemeWorkshop'
import { rollPasses } from '../theme/roll'
import { frameObjects, sceneIds, sceneObjects } from '../blocks/themeScenes'

function setup(block: ThemeBlock = {}, changed?: (dirty: boolean) => void) {
  const base = fixture(); base.client.dispose()
  const { envelope, snapshot } = base
  envelope.config.theme = block
  snapshot.theme = storedTheme(block)
  const sent: Array<{ id: string; type: string; payload: Record<string, unknown> }> = []
  const client = new BridgeClient(raw => {
    const message = raw as typeof sent[number]; sent.push(message)
    queueMicrotask(() => {
      let result: unknown = {}
      const theme = (envelope.config.theme ??= {}) as ThemeBlock
      if (message.type === 'getConfig') result = structuredClone(envelope)
      if (message.type === 'getSnapshot') result = structuredClone(snapshot)
      if (message.type === 'validateConfig') result = { valid: true, fields: [] }
      if (message.type === 'saveTheme') {
        const id = message.payload.id as string
        if (message.payload.theme === null) delete theme.mine?.[id]; else theme.mine = { ...theme.mine, [id]: message.payload.theme as OwnTheme }
      }
      if (message.type === 'useTheme') { theme.current = message.payload.id as string; snapshot.theme = storedTheme(theme) }
      client.receive({ version: 1, id: message.id, ok: true, result })
    })
  })
  function Harness() { return <ThemeWorkshop model={useDSControl(client, async () => true)} emit={() => undefined} changed={changed} /> }
  const view = render(<PadProvider client={client}><Harness /></PadProvider>)
  return { client, sent, view }
}
const settle = (ms = 60) => act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) })
const rack = () => within(screen.getByRole('group', { name: t('theme.workshop.rack.label') }))
const bar = () => within(screen.getByRole('group', { name: t('theme.workshop.actions.label') }))
const saves = (sent: Array<{ type: string; payload: Record<string, unknown> }>) => sent.filter(message => message.type === 'saveTheme')
const saveButton = () => bar().getByRole('button', { name: new RegExp(`^(${t('theme.workshop.save.action')}|${t('theme.workshop.clean.status')})$`) }) as HTMLButtonElement
const undoButton = () => bar().getByRole('button', { name: t('undo.action') }) as HTMLButtonElement
const redoButton = () => bar().getByRole('button', { name: t('redo.action') }) as HTMLButtonElement
const nudge = (step: 1 | -1 = 1) => act(() => { screen.getByRole('slider', { name: t('theme.angle.label') }).dispatchEvent(new CustomEvent(adjustEvent, { detail: { step, repeat: false }, cancelable: true })) })
const own: OwnTheme = { name: '桌面', shape: 'para', angle: 4, tex: 'flat', colors: { paper: '#ffffff', ink: '#111111', slab: '#2255ee', acid: '#ccff22', alert: '#ff4422' } }
const roll = () => bar().getByRole('button', { name: t('theme.roll.action') })
const pickAcid = (container: HTMLElement, preset = t('theme.preset.acidRain.label')) => {
  const lit = container.querySelector<HTMLElement>('.b-canvas-spot[data-part="overview.switch"]')!
  act(() => { lit.querySelector('details')!.open = true; lit.querySelector('details')!.dispatchEvent(new Event('toggle')) })
  fireEvent.click(within(within(lit).getByRole('radiogroup')).getByRole('radio', { name: preset }))
}


/** Which part (ThemeWorkshop.N.test.tsx) each test runs in, in order: about the same time each. */
const plan = [1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3]

export function runThemeWorkshop(part: number) {
const it = partOf(plan, part)
afterEach(() => setCurrentTheme(defaultPreset.theme, defaultPreset.id))
describe('工坊 › 主题 (R3-08, TB-03)', () => {
  it('looking at another theme dresses the window for now (FIX-1207), without wearing it; 用这套 wears it', async () => {
    const { client, sent, view } = setup()
    await settle()
    const acid = t('theme.preset.acidRain.label')
    act(() => { fireEvent.focus(rack().getByRole('button', { name: acid })) })
    expect(currentThemeId()).toBe(defaultPreset.id)
    expect(screen.getByRole('heading', { name: acid })).toBeTruthy()
    expect(currentTheme().colors.slab).toBe(presets[2].theme.colors.slab)
    fireEvent.click(bar().getByRole('button', { name: t('theme.workshop.wear.action') }))
    await settle()
    expect(sent.filter(message => message.type === 'useTheme').map(message => message.payload.id)).toEqual(['acidRain'])
    expect(saves(sent)).toEqual([])
    view.unmount(); client.dispose()
    // Leaving the page puts the chosen theme back on the window.
    expect(currentTheme().colors.slab).toBe(defaultPreset.theme.colors.slab)
  })

  it('a change to a preset makes an unsaved 「晴空 2」; nothing is stored until 保存', async () => {
    const changed: boolean[] = []
    const { client, sent, view } = setup({}, dirty => changed.push(dirty))
    await settle()
    expect(saveButton().disabled).toBe(true)
    expect(saveButton().textContent).toBe(t('theme.workshop.clean.status'))
    nudge()
    await settle(STEP_GAP + 50)
    const name = copyName(t('theme.preset.clearSky.label'), [])
    expect(screen.getByRole('heading', { name })).toBeTruthy()
    expect(saves(sent)).toEqual([])
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    expect(rack().getByRole('button', { name: new RegExp(name) }).textContent).toContain(t('theme.rack.unsaved.label'))
    expect(changed.at(-1)).toBe(true)
    expect(saveButton().disabled).toBe(false)
    fireEvent.click(saveButton())
    await settle()
    const saved = saves(sent).at(-1)!.payload.theme as OwnTheme
    expect(saved).toMatchObject({ name, angle: presets[0].theme.angle + 1, from: 'clearSky' })
    expect(presets[0].theme.angle).toBe(12)
    expect(saveButton().disabled).toBe(true)
    expect(bar().queryByText(t('theme.workshop.unsaved.label'))).toBeNull()
    expect(changed.at(-1)).toBe(false)
    view.unmount(); client.dispose()
  })

  it('acceptance: no change, 保存 does nothing; a colour → 没保存 → 撤销 → saved again; 重做 → 没保存', async () => {
    const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    expect(screen.getByRole('heading', { name: own.name })).toBeTruthy()
    expect(saveButton().disabled).toBe(true)
    expect(undoButton().disabled).toBe(true)
    pickAcid(view.container)
    await settle()
    expect(saveButton().disabled).toBe(false)
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    expect(currentTheme().colors.acid).toBe(presets[2].theme.colors.acid)
    fireEvent.click(undoButton())
    expect(saveButton().disabled).toBe(true)
    expect(bar().queryByText(t('theme.workshop.unsaved.label'))).toBeNull()
    expect(currentTheme().colors.acid).toBe(own.colors.acid)
    fireEvent.click(redoButton())
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    expect(saves(sent)).toEqual([])
    view.unmount(); client.dispose()
  })

  it('one history per theme; a run of lean steps is one step; ⌘Z / ⇧⌘Z; saving keeps the history', async () => {
    const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    nudge(); nudge(); nudge()
    await settle(STEP_GAP + 50)
    fireEvent.click(screen.getByRole('button', { name: t('theme.tex.label') }))
    expect(currentTheme()).toMatchObject({ angle: own.angle + 3, tex: 'holo' })
    fireEvent.keyDown(window, { key: 'z', metaKey: true })
    expect(currentTheme()).toMatchObject({ angle: own.angle + 3, tex: 'flat' })
    fireEvent.keyDown(window, { key: 'z', metaKey: true })
    expect(currentTheme()).toMatchObject({ angle: own.angle, tex: 'flat' })
    expect(undoButton().disabled).toBe(true)
    fireEvent.keyDown(window, { key: 'z', metaKey: true, shiftKey: true })
    expect(currentTheme().angle).toBe(own.angle + 3)
    fireEvent.keyDown(window, { key: 's', metaKey: true })
    await settle()
    expect(saves(sent).at(-1)!.payload.theme).toMatchObject({ angle: own.angle + 3 })
    // Back past what was saved is unsaved again.
    expect(undoButton().disabled).toBe(false)
    fireEvent.click(undoButton())
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    // Another theme has a history of its own (none).
    act(() => { fireEvent.focus(rack().getByRole('button', { name: t('theme.preset.grid.label') })) })
    expect(undoButton().disabled).toBe(true)
    view.unmount(); client.dispose()
  })

  it('renames in place: the name becomes a box, Enter keeps (one step, unsaved), Esc gives up', async () => {
    const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    fireEvent.click(bar().getByRole('button', { name: `${t('action.rename.action')} ${own.name}` }))
    let box = bar().getByRole('textbox', { name: t('theme.mine.name.label') })
    fireEvent.change(box, { target: { value: '书桌' } })
    fireEvent.keyDown(box, { key: 'Escape' })
    expect(bar().queryByRole('textbox')).toBeNull()
    expect(screen.getByRole('heading', { name: own.name })).toBeTruthy()
    fireEvent.click(bar().getByRole('button', { name: `${t('action.rename.action')} ${own.name}` }))
    box = bar().getByRole('textbox', { name: t('theme.mine.name.label') })
    fireEvent.change(box, { target: { value: '书桌' } })
    fireEvent.keyDown(box, { key: 'Enter' })
    expect(bar().queryByRole('textbox')).toBeNull()
    expect(screen.getByRole('heading', { name: '书桌' })).toBeTruthy()
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    expect(screen.queryByRole('dialog')).toBeNull()
    fireEvent.click(undoButton())
    expect(screen.getByRole('heading', { name: own.name })).toBeTruthy()
    expect(saves(sent)).toEqual([])
    view.unmount(); client.dispose()
  })

  it('用这套 on an unsaved theme saves it first, then wears it', async () => {
    const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    act(() => { fireEvent.focus(rack().getByRole('button', { name: t('theme.preset.grid.label') })) })
    nudge()
    await settle()
    fireEvent.click(bar().getByRole('button', { name: t('theme.workshop.wear.action') }))
    await settle()
    const kinds = sent.filter(message => message.type === 'saveTheme' || message.type === 'useTheme')
    expect(kinds.map(message => message.type)).toEqual(['saveTheme', 'useTheme'])
    expect(kinds[1].payload.id).toBe(kinds[0].payload.id)
    view.unmount(); client.dispose()
  })

  it('TASTE-606: 随机 makes an unsaved theme, worn by the sample at once; again replaces it; 保存 keeps it', async () => {
    const { client, sent, view } = setup()
    await settle()
    const dice = roll
    const rolledCells = () => rack().queryAllByRole('button', { name: new RegExp(t('theme.roll.name.label')) })
    fireEvent.click(dice())
    expect(rolledCells().length).toBe(1)
    const first = currentTheme()
    expect(first).not.toEqual(defaultPreset.theme)
    expect(rollPasses(first)).toBe(true)
    expect(currentThemeId()).toBe(defaultPreset.id)   // tried on, not worn
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    fireEvent.click(dice())
    expect(currentTheme()).not.toEqual(first)
    expect(rolledCells().length).toBe(1)
    const rolled = currentTheme()
    fireEvent.click(saveButton())
    await settle()
    const saved = saves(sent).at(-1)!.payload.theme as OwnTheme
    expect(saved).toMatchObject({ name: t('theme.roll.name.label'), angle: rolled.angle, tex: rolled.tex, colors: rolled.colors })
    expect(saved.from).toBeUndefined()
    // Once saved, a new roll is another theme.
    fireEvent.click(dice())
    expect(rolledCells().length).toBe(2)
    view.unmount(); client.dispose()
  })

  it('unsaved themes are gone after leaving, and nothing was stored', async () => {
    const first = setup()
    await settle()
    fireEvent.click(roll())
    fireEvent.click(rack().getByRole('button', { name: t('theme.workshop.new.action') }))
    first.view.unmount()
    await settle()
    expect(saves(first.sent)).toEqual([])
    expect(currentTheme()).toEqual(defaultPreset.theme)
    first.client.dispose()
    const again = setup()
    await settle()
    expect(again.view.container.querySelectorAll('.b-rack-item[data-theme-id^="mine-"]').length).toBe(0)
    again.view.unmount(); again.client.dispose()
  })

  it('counts the 32 own themes on saving, not before', async () => {
    const mine = Object.fromEntries(Array.from({ length: MAX_MINE }, (_, n) => [`mine-${n + 1}`, { ...own, name: `套 ${n + 1}` }]))
    const { client, sent, view } = setup({ mine })
    await settle()
    fireEvent.click(rack().getByRole('button', { name: t('theme.workshop.new.action') }))
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    fireEvent.click(saveButton())
    await settle()
    expect(saves(sent)).toEqual([])
    expect(screen.getByText(t('theme.workshop.full.status', { max: MAX_MINE }))).toBeTruthy()
    view.unmount(); client.dispose()
  })

  it('the bar: round icon actions, straight worded ones (SHAPE-03), the state tags, the red bin of 警 as a line (TB-02 moved that pair here)', async () => {
    const { client, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    const group = view.container.querySelector<HTMLElement>('.b-canvas-bar')!
    for (const button of group.querySelectorAll('button')) expect(button.hasAttribute('data-round'), button.getAttribute('aria-label') ?? button.textContent ?? '').toBe(button.classList.contains('b-icon'))
    expect(within(group).getByText(t('theme.workshop.own.status'))).toBeTruthy()
    expect(within(group).getByText(t('theme.worn.status'))).toBeTruthy()
    const bin = group.querySelector<HTMLElement>('.b-icon[data-tone="danger"]')
    expect(bin?.getAttribute('aria-label')).toBe(`${t('action.delete.action')} ${own.name}`)
    expect(group.querySelector('.b-delete-icon, svg')).toBeTruthy()
    // ST-03: 随机一套 in the bar, always (handoff §4.2), a preset looked at or an own theme; 新的一套 pinned at the shelf's
    // end, outside the themes, which scroll alone.
    expect(roll().hasAttribute('data-theme-action')).toBe(true)
    const ends = view.container.querySelector('.b-rack-ends')!
    expect([...ends.querySelectorAll('button')].map(button => button.textContent)).toEqual([t('theme.workshop.new.action')])
    expect(view.container.querySelector('.b-rack-list')!.contains(ends)).toBe(false)
    expect(rack().getByRole('button', { name: new RegExp(own.name) }).textContent).toContain(t('theme.rack.worn.label'))
    // Two groups, presets first, as many own themes as there are.
    expect([...view.container.querySelectorAll('.b-rack-group')].map(group => group.getAttribute('aria-label'))).toEqual([t('theme.workshop.preset.status'), t('theme.workshop.own.status')])
    act(() => { fireEvent.focus(rack().getByRole('button', { name: t('theme.preset.grid.label') })) })
    expect(roll()).toBeTruthy()
    // The footer's page keys (§3.14.8): □ 保存 · △ 用这套 wherever the focus is on the page.
    expect(pageKeys(rack().getByRole('button', { name: t('theme.workshop.new.action') }))).toEqual([['save', t('theme.workshop.save.action')], ['primary', t('theme.workshop.wear.action')]])
    expect(bar().getByRole('button', { name: t('theme.workshop.wear.action') }).hasAttribute('data-pad-primary')).toBe(true)
    view.unmount(); client.dispose()
  })

  it('deletes an own theme after asking', async () => {
    const { client, sent, view } = setup({ mine: { 'mine-1': own } })
    await settle()
    act(() => { fireEvent.focus(rack().getByRole('button', { name: new RegExp(own.name) })) })
    fireEvent.click(bar().getByRole('button', { name: `${t('action.delete.action')} ${own.name}` }))
    await settle()
    expect(saves(sent).at(-1)!.payload).toEqual({ id: 'mine-1', theme: null })
    view.unmount(); client.dispose()
  })

  it('names copies by the first free number; compares themes by what is stored', () => {
    expect(copyName('晴空', ['晴空', '晴空 2'])).toBe('晴空 3')
    expect(sameTheme(own, { ...own, colors: { ...own.colors, acid: own.colors.acid.toUpperCase() } })).toBe(true)
    expect(sameTheme(own, { ...own, name: '别的' })).toBe(false)
  })

  it('six guard readings, each against its floor', () => {
    const readings = guardReadings(presets[0].theme)
    expect(readings.map(reading => reading.id)).toEqual(['inkPaper', 'inkSlab', 'inkAcid', 'inkAlert', 'acidFound', 'alertLoud'])
    expect(readings.every(reading => reading.ok)).toBe(true)
    const bad = guardReadings({ ...presets[0].theme, colors: { ...presets[0].theme.colors, acid: '#ffffff' } })
    expect(bad.find(reading => reading.id === 'acidFound')!.ok).toBe(false)
  })

  it('shares the text of the theme looked at; a pasted one becomes an unsaved own theme through the guards, a bad one is refused', async () => {
    const { client, sent, view } = setup()
    await settle()
    fireEvent.click(bar().getByRole('button', { name: t('theme.workshop.share.action') }))
    const drawer = within(screen.getByRole('dialog', { name: t('theme.workshop.share.action') }))
    expect((drawer.getByRole('textbox', { name: t('theme.share.export.label') }) as HTMLInputElement).value)
      .toBe(encodeTheme(t('theme.preset.clearSky.label'), defaultPreset.theme))
    const paste = (text: string) => {
      fireEvent.change(drawer.getByRole('textbox', { name: t('theme.share.import.label') }), { target: { value: text } })
      fireEvent.click(drawer.getByRole('button', { name: t('theme.share.import.action') }))
    }
    paste('dstheme:1/para/25/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x')
    expect(drawer.getByRole('alert').textContent).toBe(t('theme.share.angle.error', { value: '25', min: -20, max: 20 }))
    paste('dstheme:1/inv/-3/glow/ffffff-0b1026-0062f2-d4ff2a-ffffff/白上白')
    await settle()
    expect(saves(sent)).toEqual([])
    expect(screen.getByRole('heading', { name: '白上白' })).toBeTruthy()
    fireEvent.click(saveButton())
    await settle()
    const saved = saves(sent).at(-1)!.payload.theme as OwnTheme
    expect(saved).toMatchObject({ name: '白上白', angle: -3, tex: 'glow' })
    expect(contrast(saved.colors.alert, '#ffffff')).toBeGreaterThanOrEqual(ALERT_FLOOR)
    view.unmount(); client.dispose()
  })

  it('FIX-1207 · 9: every part of the scene is a place to colour; looking at one rings it alone (TB-06)', async () => {
    const { client, view } = setup()
    await settle()
    const spots = [...view.container.querySelectorAll<HTMLElement>('.b-canvas-spot')]
    expect(spots.map(spot => spot.dataset.part)).toEqual([...sceneObjects.overview, ...frameObjects].map(part => part.id))
    for (const role of ['paper', 'ink', 'slab', 'acid', 'alert'] as const) expect(spots.some(spot => spot.dataset.role === role), role).toBe(true)
    // 真动作不参与配色: neither the bar nor the palette nor the rack is a place to colour.
    for (const real of ['.b-canvas-bar', '.b-canvas-side', '.b-canvas-shelf']) expect(view.container.querySelector(`${real} .b-canvas-spot`), real).toBeNull()
    const lit = view.container.querySelector<HTMLElement>('.b-canvas-spot[data-part="overview.switch"]')!
    act(() => { fireEvent.mouseEnter(lit) })
    const acid = spots.filter(spot => spot.dataset.role === 'acid')
    expect(acid.length).toBeGreaterThan(1)
    // TB-06 (§3.14.10): the one looked at gets the ring; the others of its colour get no mark at all; its colour's name is
    // said in the title's small line, not on the part.
    expect(lit.hasAttribute('data-looking')).toBe(true)
    expect(spots.some(spot => spot.hasAttribute('data-lit'))).toBe(false)
    expect(view.container.querySelector('.b-sample-title p')?.textContent).toBe(t('theme.sample.hint.looking', { name: t('theme.role.acid.label') }))
    view.unmount(); client.dispose()
  })

  it('ST-03: the scene tabs change the scene and nothing else; every scene wears the same draft and has its own parts', async () => {
    const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    pickAcid(view.container)
    await settle()
    const draft = JSON.stringify(currentTheme())
    const tabs = within(screen.getByRole('radiogroup', { name: t('theme.sample.scenes.label') }))
    for (const scene of sceneIds) {
      fireEvent.click(tabs.getByRole('radio', { name: t(`theme.sample.scene.${scene}.label`) }))
      await settle()
      expect(view.container.querySelector('.b-canvas')?.getAttribute('data-scene')).toBe(scene)
      expect([...view.container.querySelectorAll<HTMLElement>('.b-canvas-spot')].map(spot => spot.dataset.part)).toEqual([...sceneObjects[scene], ...frameObjects].map(part => part.id))
      expect(view.container.querySelector(`.b-canvas-scene [data-scene="${scene}"]`)).toBeTruthy()
      expect(JSON.stringify(currentTheme())).toBe(draft)
    }
    // Only the scene changed: nothing stored, no step of the history, the draft still unsaved.
    expect(saves(sent)).toEqual([])
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    fireEvent.click(undoButton())
    expect(currentTheme().colors.acid).toBe(own.colors.acid)
    view.unmount(); client.dispose()
  })

  it('ST-03: the five colour rows show a dot, the name and the value, and open the same strip as the scene', async () => {
    const { client, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
    await settle()
    const rows = [...view.container.querySelectorAll<HTMLElement>('.b-canvas-side .b-canvas-role')]
    expect(rows.map(row => row.dataset.role)).toEqual(['paper', 'ink', 'slab', 'acid', 'alert'])
    for (const row of rows) {
      const role = row.dataset.role as keyof OwnTheme['colors']
      expect(row.querySelector('b')?.textContent).toBe(t(`theme.role.${role}.label`))
      expect(row.querySelector('code')?.textContent).toBe(own.colors[role].toUpperCase())
    }
    const acidRow = rows[3]
    act(() => { acidRow.querySelector('details')!.open = true; acidRow.querySelector('details')!.dispatchEvent(new Event('toggle')) })
    fireEvent.click(within(within(acidRow).getByRole('radiogroup')).getByRole('radio', { name: t('theme.preset.acidRain.label') }))
    await settle()
    expect(currentTheme().colors.acid).toBe(presets[2].theme.colors.acid)
    expect(acidRow.querySelector('details')!.open).toBe(false)
    expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
    view.unmount(); client.dispose()
  })

  it('TB-05 / ST-03: the lean and the texture are rows of the palette, in the walk; the slab edge is the mouse\'s', async () => {
    const { client, view } = setup()
    await settle()
    const side = within(view.container.querySelector<HTMLElement>('.b-canvas-side')!)
    const grip = side.getByRole('slider', { name: t('theme.angle.label') })
    const edge = view.container.querySelector<HTMLElement>('.b-spot-edge')!
    expect(edge.closest('[data-pad-skip]')).toBe(edge)
    const before = Number(grip.getAttribute('aria-valuenow'))
    act(() => { grip.dispatchEvent(new CustomEvent(adjustEvent, { cancelable: true, detail: { step: -1, repeat: false } })) })
    await settle()
    expect(Number(side.getByRole('slider', { name: t('theme.angle.label') }).getAttribute('aria-valuenow'))).toBe(before - 1)
    expect(side.getByRole('slider', { name: t('theme.angle.label') }).getAttribute('aria-valuetext')).toBe(t('theme.angle.right.label', { degrees: before - 1 }))
    const texture = currentTheme().tex
    act(() => { fireEvent.click(side.getByRole('button', { name: t('theme.tex.label') })) })
    await settle()
    expect(currentTheme().tex).not.toBe(texture)
    view.unmount(); client.dispose()
  })

  // ST-04 (STAGE tasks.md, acceptance T2 / T3 / T7): the five colours by one vocabulary, a click opens the whole spectrum,
  // closing keeps one step, giving up puts it back, 按住对照 shows the theme before editing and changes nothing.
  if (plan.slice(18).includes(part)) describe('ST-04 · 画面调色、对照', () => {
    const openIn = (place: HTMLElement) => act(() => { place.querySelector('details')!.open = true; place.querySelector('details')!.dispatchEvent(new Event('toggle')) })
    const plane = (place: HTMLElement) => place.querySelector<HTMLElement>('.b-spectrum-plane')!
    /** Picked up through the controller engine (✕ / Enter on a `data-pad-hold`), then keys, which the engine hands to it. */
    const carry = (element: HTMLElement, ...keys: string[]) => {
      act(() => { element.focus() })
      // The engine's first key only shows the focus ring (pad engine 5.8); the next ✕ picks it up.
      for (let i = 0; i < 2 && element.getAttribute('data-held') === null; i++) act(() => { fireEvent.keyDown(element, { key: 'Enter' }) })
      expect(element.getAttribute('data-held')).toBe('true')
      for (const key of keys) act(() => { fireEvent.keyDown(element, { key }) })
    }
    /** Typed into the value box from the keyboard (a key starts the edit, Enter keeps it: pad engine, UNIFY). */
    const typeHex = (box: HTMLElement, text: string) => {
      act(() => { box.focus() })
      act(() => { fireEvent.keyDown(box, { key: '#' }) })
      act(() => { fireEvent.change(box, { target: { value: text } }) })
      act(() => { fireEvent.keyDown(box, { key: 'Enter' }) })
    }
    const row = (container: HTMLElement, role: string) => container.querySelector<HTMLElement>(`.b-canvas-side .b-canvas-role[data-role="${role}"]`)!

    it('the five names are 底色、字色、面板、高光、警示, on the rows and as said on the sample', async () => {
      const { client, view } = setup()
      await settle()
      expect([...view.container.querySelectorAll('.b-canvas-side .b-canvas-role-head > b')].map(b => b.textContent)).toEqual(['底色', '字色', '面板', '高光', '警示'])
      const lit = view.container.querySelector<HTMLElement>('.b-canvas-spot[data-part="overview.switch"]')!
      act(() => { fireEvent.mouseEnter(lit) })
      expect(view.container.querySelector('.b-sample-title p')?.textContent).toBe(t('theme.sample.hint.looking', { name: '高光' }))
      view.unmount(); client.dispose()
    })

    it('a row opens the whole spectrum at once (plane, hue, value box, candidates; no 「更多」), focused on its plane', async () => {
      const { client, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const acidRow = row(view.container, 'acid')
      openIn(acidRow)
      await settle()
      const panel = acidRow.querySelector<HTMLElement>('.b-popover-panel')!
      expect(panel.querySelector('.b-spectrum-plane')).toBeTruthy()
      expect(panel.querySelector('.b-spectrum-hue')).toBeTruthy()
      expect(within(panel).getByRole('textbox', { name: t('color.spectrum.hex.label') })).toBeTruthy()
      expect(within(panel).getByRole('radiogroup', { name: t('color.spectrum.swatches.label') })).toBeTruthy()
      expect(panel.querySelector('.b-swatch-custom, .b-colorpad')).toBeNull()
      expect(panel.textContent).not.toContain(t('color.more.name'))
      expect(document.activeElement).toBe(plane(acidRow))
      view.unmount(); client.dispose()
    })

    it('moving on the plane is worn at once and stored nowhere; closing keeps it as one step of the history', async () => {
      const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const acidRow = row(view.container, 'acid')
      openIn(acidRow)
      await settle()
      carry(plane(acidRow), 'ArrowLeft', 'ArrowLeft', 'ArrowDown', 'PageUp')
      const tried = currentTheme().colors.acid
      expect(tried).not.toBe(own.colors.acid)
      // Tried, not kept: the row shows it, but no history yet and nothing stored.
      expect(acidRow.querySelector('code')?.textContent).toBe(tried.toUpperCase())
      expect(undoButton().disabled).toBe(true)
      // ✕ on the held plane keeps it and closes, the focus back on the row.
      act(() => { fireEvent.keyDown(plane(acidRow), { key: 'Enter' }) })
      await settle()
      expect(acidRow.querySelector('details')!.open).toBe(false)
      expect(document.activeElement).toBe(acidRow.querySelector('summary'))
      expect(currentTheme().colors.acid).toBe(tried)
      expect(saves(sent)).toEqual([])
      fireEvent.click(undoButton())
      expect(currentTheme().colors.acid).toBe(own.colors.acid)
      expect(undoButton().disabled).toBe(true)
      view.unmount(); client.dispose()
    })

    it('a click on another theme that closes the spectrum keeps the colour on the theme it was picked on', async () => {
      const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const slabRow = row(view.container, 'slab')
      openIn(slabRow)
      await settle()
      carry(plane(slabRow), 'ArrowLeft', 'ArrowLeft')
      const tried = currentTheme().colors.slab
      const other = rack().getByRole('button', { name: t('theme.preset.acidRain.label') })
      // The outside press closes the layer; the click then looks at 酸雨 before the layer's close is heard.
      act(() => { fireEvent.pointerDown(other); fireEvent.focus(other); fireEvent.click(other) })
      await settle()
      expect(slabRow.querySelector('details')!.open).toBe(false)
      expect(rack().queryByRole('button', { name: copyName(t('theme.preset.acidRain.label'), []) })).toBeNull()
      act(() => { fireEvent.focus(rack().getByRole('button', { name: new RegExp(`^${own.name}`) })) })
      await settle()
      expect(currentTheme().colors.slab).toBe(tried)
      expect(saves(sent)).toEqual([])
      view.unmount(); client.dispose()
    })

    it('○ / Esc gives up: what it was before opening comes back, no step, nothing stored; 还原此色 does the same without closing', async () => {
      const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const slabRow = row(view.container, 'slab')
      openIn(slabRow)
      await settle()
      carry(plane(slabRow), 'ArrowLeft', 'ArrowLeft')
      expect(currentTheme().colors.slab).not.toBe(own.colors.slab)
      fireEvent.click(within(slabRow).getByRole('button', { name: t('color.spectrum.restore.action') }))
      expect(currentTheme().colors.slab).toBe(own.colors.slab)
      expect(slabRow.querySelector('details')!.open).toBe(true)
      carry(plane(slabRow), 'ArrowLeft')
      expect(currentTheme().colors.slab).not.toBe(own.colors.slab)
      act(() => { fireEvent.keyDown(plane(slabRow), { key: 'Escape' }) })
      await settle()
      expect(slabRow.querySelector('details')!.open).toBe(false)
      expect(currentTheme().colors.slab).toBe(own.colors.slab)
      expect(undoButton().disabled).toBe(true)
      expect(saves(sent)).toEqual([])
      expect(bar().queryByText(t('theme.workshop.unsaved.label'))).toBeNull()
      view.unmount(); client.dispose()
    })

    it('a part on the sample opens the same spectrum as its row; the value box takes a typed colour', async () => {
      const { client, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      for (const scene of sceneIds) {
        fireEvent.click(within(screen.getByRole('radiogroup', { name: t('theme.sample.scenes.label') })).getByRole('radio', { name: t(`theme.sample.scene.${scene}.label`) }))
        await settle()
        for (const role of ['paper', 'ink', 'slab', 'acid', 'alert'] as const) {
          const part = [...sceneObjects[scene], ...frameObjects].find(item => item.role === role)!
          const spot = view.container.querySelector<HTMLElement>(`.b-canvas-spot[data-part="${part.id}"]`)!
          expect(spot.querySelector('.b-spectrum')?.getAttribute('aria-label'), part.id).toBe(t(`theme.role.${role}.label`))
        }
      }
      const spot = view.container.querySelector<HTMLElement>('.b-canvas-spot[data-part="settings.focus"]')!
      openIn(spot)
      await settle()
      const box = within(spot).getByRole('textbox', { name: t('color.spectrum.hex.label') })
      typeHex(box, '#12ab34')
      expect(currentTheme().colors.acid).toBe('#12ab34')
      // A click outside keeps it (one step).
      act(() => { fireEvent.pointerDown(document.body) })
      await settle()
      expect(spot.querySelector('details')!.open).toBe(false)
      expect(currentTheme().colors.acid).toBe('#12ab34')
      expect(row(view.container, 'acid').querySelector('code')?.textContent).toBe('#12AB34')
      fireEvent.click(undoButton())
      expect(currentTheme().colors.acid).toBe(own.colors.acid)
      view.unmount(); client.dispose()
    })

    it('按住对照 shows the theme before editing on the sample and the window; letting go in every way brings the draft back, with no step and nothing stored', async () => {
      const { client, sent, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const compare = () => bar().getByRole('button', { name: t('theme.compare.action') }) as HTMLButtonElement
      // Nothing changed yet: nothing to compare.
      expect(compare().disabled).toBe(true)
      pickAcid(view.container)
      await settle()
      const draft = JSON.stringify(currentTheme())
      expect(compare().disabled).toBe(false)
      const undoBefore = undoButton().disabled
      const letGo: Array<[string, () => void]> = [
        ['button up', () => fireEvent.pointerUp(compare())],
        ['focus gone', () => fireEvent.blur(compare())],
        ['window left', () => window.dispatchEvent(new Event('blur'))],
        ['scene switched', () => fireEvent.click(within(screen.getByRole('radiogroup', { name: t('theme.sample.scenes.label') })).getByRole('radio', { name: t('theme.sample.scene.keys.label') }))],
        ['controller put down', () => compare().dispatchEvent(new CustomEvent('padhold', { detail: false, bubbles: true }))],
      ]
      for (const [how, release] of letGo) {
        if (how === 'controller put down') act(() => { compare().dispatchEvent(new CustomEvent('padhold', { detail: true, bubbles: true })) })
        else act(() => { fireEvent.pointerDown(compare(), { button: 0 }) })
        await settle(10)
        expect(currentTheme().colors.acid, how).toBe(own.colors.acid)
        expect(view.container.querySelector('.b-canvas-sample')?.getAttribute('style') ?? '', how).not.toContain(presets[2].theme.colors.acid)
        expect(compare().getAttribute('aria-pressed'), how).toBe('true')
        act(release)
        await settle(10)
        expect(JSON.stringify(currentTheme()), how).toBe(draft)
        expect(compare().getAttribute('aria-pressed'), how).toBe('false')
      }
      expect(saves(sent)).toEqual([])
      expect(undoButton().disabled).toBe(undoBefore)
      expect(bar().getByText(t('theme.workshop.unsaved.label'))).toBeTruthy()
      fireEvent.click(undoButton())
      expect(undoButton().disabled).toBe(true)
      view.unmount(); client.dispose()
    })

    it('the contrast guard says why and what it becomes, before (in the spectrum) and after (on the footer)', async () => {
      const theme = { shape: 'para' as const, angle: 0, tex: 'flat' as const, colors: { ...own.colors } }
      const faint = guardNote(theme, 'alert', '#fff0f0')!
      expect(faint).toContain(`${ALERT_FLOOR}:1`)
      const held = /#[0-9A-F]{6}/.exec(faint)![0].toLowerCase()
      expect(contrast(held, theme.colors.paper)).toBeGreaterThanOrEqual(ALERT_FLOOR)
      expect(guardNote(theme, 'alert', own.colors.alert)).toBeNull()
      expect(guardNote(theme, 'ink', '#fefefe')).toContain(t('theme.guard.ink.status', { hex: '#000000' }).split('，')[0])
      expect(guardNote(theme, 'acid', theme.colors.paper)).toBe(t('theme.guard.focus.status'))
      const { client, view } = setup({ current: 'mine-1', mine: { 'mine-1': own } })
      await settle()
      const alertRow = row(view.container, 'alert')
      openIn(alertRow)
      await settle()
      const box = within(alertRow).getByRole('textbox', { name: t('color.spectrum.hex.label') })
      typeHex(box, '#fff0f0')
      expect(alertRow.querySelector('.b-spectrum-note[data-guard]')?.textContent).toBe(faint)
      act(() => { fireEvent.pointerDown(document.body) })
      await settle()
      expect(currentTheme().colors.alert).toBe(held)
      expect(document.body.textContent).toContain(t('theme.workshop.guard.status', { floor: ALERT_FLOOR, hex: held.toUpperCase() }))
      view.unmount(); client.dispose()
    })
  })
})
}
