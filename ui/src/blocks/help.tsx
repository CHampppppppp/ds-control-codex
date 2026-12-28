// 帮助层（design.md §3.7 文字制度的第四层「帮助：步骤、原理，用户主动打开」）。
//
// The help of one item: a title, a few paragraphs (each may lead with a short bold name), and a diagram if it has one.
// It is the edit drawer (`Drawer`) that only says something: it slides in from the right in the bar's ink, ends in one
// button 「知道了」, and ○ / Esc / that button close it and put the focus back where it was.
//
// How it is opened: whatever has the help is given `help={topic}` —
//   • an option row (`SwitchRow`, `ChoiceRow`, `AmountRow`, `OpenRow`, `LayerRow`) or a plain `Row`;
//   • a group of them (`OptionGroup`), a `Card`, a `Drawer` (the help of the whole drawer, one layer above it);
//   • anything else: `<HelpArea topic={…}>…</HelpArea>` around it (a lab page, a stage).
// Then —
//   • Options anywhere in it opens it (the hint bar says 「帮助」), unless the focus is on something nearer that has its
//     own Options (a row's menu, a row's own help). A row with its own Options menu gets 「帮助」 as its last item.
//   • With the mouse, the small ? beside its name (`HelpButton`; the controller does not stop on it).
// Or open it yourself: `<HelpLayer topic={…} onClose={…} />`.
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { t } from '../i18n'
import { Drawer } from './drawer'
import { HelpButton } from './buttons'
import { drawDiagram, hasDiagram } from './context'
import './help.css'

export interface HelpTopic {
  /** What it is about (「双机切换」): the layer's heading. */
  title: string
  /** The steps or the reasons, in order. `name`: a short bold lead (「准备：」). */
  paragraphs: { name?: ReactNode; text: ReactNode }[]
  /** A registered diagram's id (`registerDiagram`), drawn above the text. */
  diagram?: string
}

/** `back`: opened from a drawer, that drawer's title (the way back at the top, as for a deeper drawer). */
export function HelpLayer({ topic, onClose, back }: { topic: HelpTopic; onClose: () => void; back?: string }) {
  return <Drawer title={topic.title} label={t('help.label', { name: topic.title })} onClose={onClose} back={back} closeAction={t('help.done.action')} initialFocus=".b-drawer-done">
    <div className="b-help" data-help={topic.title}>
      {topic.diagram && hasDiagram(topic.diagram) && <svg className="b-help-art" viewBox="0 0 168 168" aria-hidden="true">{drawDiagram(topic.diagram)}</svg>}
      {topic.paragraphs.map((paragraph, index) => <p key={index} className="b-help-text">
        {paragraph.name && <strong>{paragraph.name}</strong>}{paragraph.text}
      </p>)}
    </div>
  </Drawer>
}

/**
 * What a block needs to carry `help`: put `attrs` and `ref` on its element, `button` beside its name, `layer` anywhere.
 * Options on that element (the engine sends `padoptions` to the nearest element with `data-pad-options`) opens it.
 * `of`: what it is the help of, for the ?'s name (「帮助 双机」). `back`: inside a drawer, its title.
 */
export function useHelp<E extends HTMLElement = HTMLElement>(help: HelpTopic | undefined, of?: string, back?: string) {
  const ref = useRef<E | null>(null)
  const [open, setOpen] = useState(false)
  useEffect(() => {
    const element = ref.current
    if (!element || !help) return
    const show = (event: Event) => {
      // Only its own: not one that reached it from a drawer opened inside it (a deeper drawer is inside it in the page).
      const focus = document.activeElement
      if (event.target !== element || (focus && focus.closest('dialog') !== element.closest('dialog') && focus.closest('dialog') !== (element as HTMLElement))) return
      event.preventDefault(); setOpen(true)
    }
    element.addEventListener('padoptions', show)
    return () => element.removeEventListener('padoptions', show)
  }, [help])
  return {
    ref, show: () => setOpen(true),
    attrs: help ? { 'data-pad-options': t('help.open.action'), 'data-help': '' } : {},
    button: help ? <HelpButton className="b-help-mark" of={of} tabIndex={-1} data-pad-skip=""
      onClick={event => { event.stopPropagation(); setOpen(true) }} /> : null,
    // On the body: a drawer, and its clicks must not reach what it is the help of (they still do through React).
    layer: open && help ? createPortal(<HelpLayer topic={help} back={back} onClose={() => setOpen(false)} />, document.body) : null,
  }
}

/** Help for a part of the page that is not one block (a lab page, a stage): Options anywhere in it, or the ? at its
 *  top right. */
export function HelpArea({ topic, children }: { topic: HelpTopic; children: ReactNode }) {
  const help = useHelp<HTMLDivElement>(topic, topic.title)
  return <div ref={help.ref} className="b-help-area" {...help.attrs}>
    {help.button}
    {children}
    {help.layer}
  </div>
}
