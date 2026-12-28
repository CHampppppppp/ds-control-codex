// M2 (GH#6): the memo save form walked from top to bottom by the controller only,
// through the panel's own path (navigation events into `window.__dsControl`, requests out through `post`), never
// the mouse (MP-01: the five things of design.md §3.16, the actions in one line): rows with ↑ ↓, tag chips with ← → and ✕, 「新标签」 opening a small box, the 去向 list opened with ✕ and
// with R2 (the drawer feel on the trigger while its head has the focus), ↑ ↓ / ✕ / ○ inside it, ○ leaving the form.
import { act, render } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { PanelEditor, type PanelMessage } from './PanelEditor'
import { place } from '../pad/testLayout'
import { t } from '../i18n'
import type { PadKey } from '../contracts'

const focusables = 'button, input, textarea, [role="option"]'
/** jsdom has no layout: one line per row of the form, the things in a line side by side (chips, the toolbar, buttons);
 *  a thing alone in its row is as wide as the form. */
function layout(root: ParentNode) {
  let top = 0
  const lines = new Map<Element, number>()
  for (const element of root.querySelectorAll<HTMLElement>(focusables)) {
    // MP-01: the tags and the paperclip share the sheet's lower edge.
    const line = element.closest('.memo-editor-foot') ?? element.closest('.b-chips, .memo-editor-tools, .b-inline, [role="listbox"]') ?? element
    const vertical = line.matches('[role="listbox"]')
    if (!lines.has(line) || vertical) { top += 50; lines.set(line, 0) }
    const left = 20 + lines.get(line)! * 110
    lines.set(line, lines.get(line)! + (vertical ? 0 : 1))
    // A row of its own (the title, the text, 去向) runs the width of the form, as the form's one column does.
    place(element, left, top, line === element ? 900 : 100, 30)
  }
  for (const element of root.querySelectorAll('[data-pad-page], [data-pad-menu], [role="dialog"], dialog')) place(element, 0, 0, 1000, top + 50)
}

function panel() {
  const posted: PanelMessage[] = []
  // The panel's receiving end (`memo/panel.tsx` puts one up before the page starts; the pad layer wraps it).
  const host = window as unknown as { __dsControl?: { receive: (message: unknown) => void } }
  host.__dsControl = { receive: () => undefined }
  const send = (message: unknown) => host.__dsControl!.receive(message)
  const post = (message: PanelMessage) => { posted.push(message); return Promise.resolve(message.type === 'ready' ? null : {}) }
  const view = render(<PanelEditor post={post} />)
  act(() => window.__dsMemoEditor!.review!({ stamp: '10:00', seconds: 65, title: '想到一件事', text: '正文', known: ['想法', 'bug'], tags: [],
    repositories: [{ id: 'gl:ds', label: 'ds-control' }], target: '' }))
  const root = view.container
  // The 去向 list opens in a layer of its own on the page (the dropdown's, SHAPE-06), outside the form.
  const relayout = () => layout(document.body)
  relayout()
  act(() => send({ version: 1, type: 'padMode', payload: { active: true, surface: 'memoPanel', swapConfirm: false } }))
  const press = (key: PadKey) => { relayout(); act(() => send({ version: 1, type: 'pad', payload: { key, repeat: false } })); relayout() }
  const sent = (type: string, field: string) => posted.flatMap(message => message.type === type && 'payload' in message ? [String(message.payload[field])] : [])
  const cues = () => sent('padCue', 'cue')
  const triggers = () => sent('padTrigger', 'r2')
  const forms = () => posted.filter((message): message is Extract<PanelMessage, { type: 'form' }> => message.type === 'form')
  const footer = () => document.querySelector('.b-footer')?.textContent ?? ''
  const active = () => document.activeElement as HTMLElement
  const head = () => root.querySelector<HTMLElement>('[role="combobox"]')!
  const opened = () => head().getAttribute('aria-expanded') === 'true'
  return { root, posted, sent, press, cues, triggers, forms, footer, active, head, opened, relayout }
}

afterEach(() => { delete (window as { __dsControl?: unknown }).__dsControl })

describe('随手记保存界面，只用手柄 (M2)', () => {
  it('walks every row, picks tags, adds one, opens 去向 with ✕ and with R2, and leaves with ○', () => {
    const f = panel()
    // Open: the focus is on the title and the footer already lists the keys (no first press needed).
    expect(f.active().getAttribute('aria-label')).toBe(t('memo.heading.label'))
    expect(f.footer()).toContain(t('pad.hint.edit.action'))
    expect(f.footer()).toContain(t('action.back.action'))

    // ↓ row by row down to the tags; each step is a move click.
    let steps = 0
    while (!f.active().closest('.b-chips') && steps++ < 8) f.press('down')
    expect(f.active().textContent).toBe('想法')
    expect(f.cues().filter(cue => cue === 'select').length).toBe(steps)

    // ← → along the chips; ✕ toggles one on and off.
    f.press('right')
    expect(f.active().textContent).toBe('bug')
    f.press('confirm')
    expect(f.active().getAttribute('aria-pressed')).toBe('true')
    expect(f.forms().at(-1)?.tags).toEqual(['bug'])
    expect(f.cues().at(-1)).toBe('activate')
    f.press('left'); f.press('confirm')
    expect(f.forms().at(-1)?.tags).toEqual(['bug', '想法'])
    f.press('confirm')
    expect(f.forms().at(-1)?.tags).toEqual(['bug'])

    // The last chip, 「新标签」: ✕ opens a small box already being edited, with the controller's ordinary mappings.
    f.press('right'); f.press('right')
    expect(f.active().textContent).toBe(t('memo.tag.new.label'))
    // MP-01: the tags share the sheet's lower edge with the paperclip: → past the last chip goes on to it, ← comes back.
    f.press('right')
    expect(f.active().getAttribute('aria-label')).toBe(t('markdown.attach.label'))
    expect(f.cues().at(-1)).toBe('select')
    f.press('left')
    expect(f.active().textContent).toBe(t('memo.tag.new.label'))
    f.press('confirm')
    const box = f.active() as HTMLInputElement
    expect(box.tagName).toBe('INPUT')
    expect(box.getAttribute('aria-label')).toBe(t('memo.tag.new.label'))
    expect(f.sent('padFocus', 'kind').includes('edit'), 'voice input works in it').toBe(true)
    expect(f.cues().at(-1)).toBe('open')
    act(() => { const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!; set.call(box, '灵感'); box.dispatchEvent(new Event('input', { bubbles: true })) })
    f.press('confirm')
    expect(f.forms().at(-1)?.tags).toEqual(['bug', '灵感'])
    expect(f.active().textContent, 'back on the chip').toBe(t('memo.tag.new.label'))
    // ○ in the box gives up: the chip again, nothing added.
    f.press('confirm'); f.press('back')
    expect(f.active().textContent).toBe(t('memo.tag.new.label'))
    expect(f.forms().at(-1)?.tags).toEqual(['bug', '灵感'])

    // ↓ to 去向: the head says ✕ and R2 open it, and R2 gets the drawer's resistance while the focus is there.
    // MP-01: 去向 is the first of the actions' line; ↓ lands on the nearest of them, ← walks to it.
    f.press('down')
    for (let n = 0; f.active() !== f.head() && n < 3; n++) f.press('left')
    const head = f.active()
    expect(head).toBe(f.head())
    expect(head.textContent).toBe(t('memo.destination.memo.name'))
    expect(f.triggers().at(-1)).toBe('drawer')
    expect(f.footer()).toContain(t('pad.hint.pull.action'))

    // R2 (pulled to the bottom, Swift sends it then): open + the drawer's rise; the focus goes onto the chosen one.
    f.press('nextSection')
    expect(f.opened()).toBe(true)
    expect(f.cues()).toContain('open')
    expect(f.active().getAttribute('role')).toBe('option')
    expect(f.active().textContent).toBe(t('memo.destination.memo.name'))
    expect(f.triggers().at(-1), 'no resistance inside the list').toBe('none')
    // ↑ ↓ choose inside the list only, with a wall at each end.
    f.press('down')
    expect(f.active().textContent).toBe('ds-control')
    f.press('down'); f.press('down')
    expect(f.active().textContent).toBe(t('memo.destination.new.name'))
    expect(f.cues().at(-1)).toBe('wall')
    f.press('up')
    // ✕ sets it and closes the list; the focus is back on the head, which shows the choice.
    f.press('confirm')
    expect(f.cues().includes('activate')).toBe(true)
    expect(f.forms().at(-1)?.target).toBe('gl:ds')
    expect(f.opened()).toBe(false)
    expect(f.active()).toBe(head)
    // SHAPE-07: the head says the repository's short name.
    expect(head.textContent).toBe('ds-control')
    expect(f.triggers().at(-1)).toBe('drawer')

    // ✕ opens it too; ○ closes it without changing anything.
    f.press('confirm')
    expect(f.opened()).toBe(true)
    f.press('down')
    f.press('back')
    expect(f.opened()).toBe(false)
    expect(f.active()).toBe(head)
    expect(f.forms().at(-1)?.target).toBe('gl:ds')

    // MP-01: the bin and 保存 are on 去向's line, to its right; ○ anywhere in the form is the bin, which asks first
    // (it deletes the recording).
    f.press('right')
    expect(f.active().getAttribute('aria-label')).toBe(t('action.delete.action'))
    expect(f.cues().at(-1)).toBe('select')
    f.press('right')
    expect(f.active().textContent).toBe(t('action.save.action'))
    f.press('back')
    expect(document.body.textContent).toContain(t('memo.delete.question'))
    expect(f.posted.every(message => message.type !== 'discard'), 'nothing is deleted before the answer').toBe(true)
  })
})
