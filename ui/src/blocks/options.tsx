// TASTE-507 · 选项列表 (design.md §3.6 「选项 + 情境」, the settings layout of §3.10). The list beside the context panel:
// option rows (TASTE-204) in groups under a small heading, and rows that go one layer in.
//
// - `OptionGroup`: a small heading over its rows (the mock's `.opts h3`). No card, no frame.
// - `LayerRow`: an option row whose value is 「›」. ✕ / Enter / a click goes one layer in, in place: the list shows that
//   layer alone under 「‹ <the page>」, and the context panel stays beside it (what is in the layer still has its
//   sentence, default and range there). ○ / Esc / the back button come back out, onto the row that went in.
//   It is how 「更多」 (the rarely changed items) and a list (each App's colours) open.
// - The layer host is `SettingsColumn` with `context`: one layer at a time.
import { ReachBands } from './edgeRoom'
import { Children, createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState, type KeyboardEvent, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { ChevronLeft } from 'lucide-react'
import { OpenRow } from './rows'
import { Rows } from './layout'
import { More } from '../pad/More'
import { useHelp, type HelpTopic } from './help'
import { usePadCue } from '../pad/PadLayer'
import { t } from '../i18n'
import './options.css'

/** Space under the list: the bottom bar and a gap (design.md §3.10: 「底下留 24」). */
const BELOW = 48 + 24

/** The list column. Taller than the window, it scrolls by itself (design.md §3.10 设置 › 列表), so the context panel beside
 *  it stays where it is; the bottom of its scroll is the bottom bar. */
export function OptionList({ children }: { children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const element = ref.current
    if (!element) return
    const fit = () => element.style.setProperty('--b-list-height', `${Math.max(240, window.innerHeight - element.getBoundingClientRect().top - window.scrollY - BELOW)}px`)
    fit()
    window.addEventListener('resize', fit)
    // D-03: mounted while its page is still hidden it measures a top of 0; measured again when it gets its place.
    const watch = typeof ResizeObserver === 'function' ? new ResizeObserver(fit) : null
    if (element.parentElement) watch?.observe(element.parentElement)
    return () => { window.removeEventListener('resize', fit); watch?.disconnect() }
  }, [])
  // SHAPE-02 (§3.17): the list is a straight column left of the slab's left edge (the window layout gives it its width,
  // --settings-list); its focused row reaches over the edge.
  return <>
    <ReachBands pane={ref} />
    <div ref={ref} className="b-settings-list">{children}</div>
  </>
}

/** A group of option rows under a small heading; without a title, just the rows (the first group of a page). Nothing
 *  when it has no rows (the App has none of them): no heading over nothing. */
/** `help`: the help of the whole group (Options on any of its rows that has none of its own; the ? by its name). */
export function OptionGroup({ title, help, children }: { title?: string; help?: HelpTopic; children: ReactNode }) {
  const helping = useHelp<HTMLDivElement>(help, title)
  if (Children.toArray(children).length === 0) return null
  return <div ref={helping.ref} className="b-opt-group" role={title ? 'group' : undefined} aria-label={title} {...helping.attrs}>
    {title ? <h3 className="b-opt-group-title">{title}{helping.button}</h3> : helping.button}
    {children}
    {helping.layer}
  </div>
}

/** `setting`: the row that went in (the context panel falls back to its item inside the layer). */
interface Layer { title: string; setting?: string; leave: () => void; /** Closed for another one: the focus is not put back. */ drop: () => void }
interface Host { name: string; slot: HTMLElement | null; layer: Layer | null; enter: (layer: Layer) => void; leave: () => void }
const HostContext = createContext<Host | null>(null)
/** The rows on the page that go one layer in, by `setting`, for `openLayer`. */
const layerRows = new Map<string, { open: (from: HTMLElement | null) => void; close: () => void }>()
/** Opens the layer of a row of this page from elsewhere on it (a computer on the board); the way back is to where the focus was. */
export function openLayer(setting: string): void { layerRows.get(setting)?.open(document.activeElement instanceof HTMLElement ? document.activeElement : null) }
/** Closes the layer of a row of this page, if it is open, from elsewhere on it: the focus stays where it is. */
export function closeLayer(setting: string): void { layerRows.get(setting)?.close() }
/** Goes back out of the open layer (from inside it: what it was for is done). */
export function useLeaveLayer(): () => void {
  const host = useContext(HostContext), latest = useRef(host); latest.current = host
  return useCallback(() => latest.current?.layer?.leave(), [])
}

/** The list part of `SettingsColumn` with `context`: the page's rows, or the one layer that is open. */
export function LayerHost({ name, children }: { name: string; children: ReactNode }) {
  const [layer, setLayer] = useState<Layer | null>(null)
  const [slot, setSlot] = useState<HTMLElement | null>(null)
  const cue = usePadCue()
  // UI-0.6.1: a layer opens at its top, however far down the page its row was; back out, the page is where it was left.
  // `pageTop` is read as the row is pressed: once the page is hidden, a shorter layer has already clamped the scroll.
  const page = useRef<HTMLDivElement>(null), pageTop = useRef(0)
  const open = !!layer
  useLayoutEffect(() => {
    const list = open ? page.current?.closest<HTMLElement>('.b-settings-list') : null
    if (!list) return
    const left = pageTop.current
    list.scrollTop = 0
    return () => { list.scrollTop = left }
  }, [open])
  const host: Host = { name, slot, layer, enter: next => { if (layer) layer.drop(); else pageTop.current = page.current?.closest('.b-settings-list')?.scrollTop ?? 0; setLayer(next); cue('open') }, leave: () => setLayer(null) }
  const back = () => { cue('close'); layer?.leave() }
  // ○ from the controller comes as Esc (`data-pad-escape`); the engine plays `close` itself. Here: on the way back; in
  // the layer's own rows, `LayerRow` catches it (a portal's events bubble through React's tree).
  const onKeyDown = (event: KeyboardEvent) => {
    if (event.key !== 'Escape' || !layer) return
    event.preventDefault(); event.stopPropagation(); layer.leave()
  }
  return <HostContext.Provider value={host}>
    <div ref={page} className="b-layer-page" hidden={!!layer}>{children}</div>
    <section className="b-layer" hidden={!layer} aria-label={layer?.title} data-layer-of={layer?.setting} data-pad-escape={layer ? '' : undefined} onKeyDown={onKeyDown}>
      <button type="button" className="b-layer-back" aria-label={t('drawer.back.label', { name })} onClick={back}>
        <ChevronLeft size={17} aria-hidden="true" /><span>{name}</span>
      </button>
      {layer && <h3 className="b-opt-group-title b-layer-title">{layer.title}</h3>}
      <div ref={setSlot} className="b-layer-body" />
    </section>
  </HostContext.Provider>
}

/** A row that goes one layer in (see the top of the file). `children` is the layer; it is only mounted while open. */
export function LayerRow({ title, value, setting, disabled, help, children }: { title: string; value?: ReactNode; setting?: string; disabled?: boolean; help?: HelpTopic; children: ReactNode }) {
  const host = useContext(HostContext)
  const [open, setOpen] = useState(false)
  const row = useRef<HTMLElement | null>(null)
  const anchor = useRef<HTMLSpanElement>(null)
  const leave = () => { setOpen(false); host?.leave() }
  const latest = useRef(leave); latest.current = leave
  // Back on the row that went in, once the page's rows are shown again.
  const [returning, setReturning] = useState(false)
  useLayoutEffect(() => {
    if (!returning || host?.layer) return
    setReturning(false); row.current?.focus({ preventScroll: true })
  }, [returning, host?.layer])
  // Into the layer: its first control; a layer that only says something (双机's 使用说明): its way back.
  useEffect(() => {
    if (!open || !host?.slot) return
    const first = host.slot.querySelector<HTMLElement>('[tabindex="0"], button:not([disabled]), input, select, textarea')
      ?? host.slot.parentElement?.querySelector<HTMLElement>('.b-layer-back')
    first?.focus({ preventScroll: true })
  }, [open, host?.slot])
  const enter = useRef<(from: HTMLElement | null) => void>(() => undefined), shut = useRef(() => undefined as void)
  useEffect(() => {
    if (!setting || disabled) return
    const run = { open: (from: HTMLElement | null) => enter.current(from), close: () => shut.current() }
    layerRows.set(setting, run)
    return () => { if (layerRows.get(setting) === run) layerRows.delete(setting) }
  }, [setting, disabled])
  if (!host) throw new Error('LayerRow needs a SettingsColumn with `context` around it')
  const go = (from?: HTMLElement | null) => {
    if (open) return
    row.current = from ?? anchor.current?.previousElementSibling as HTMLElement | null
    setOpen(true); host.enter({ title, setting, leave: () => { latest.current(); setReturning(true) }, drop: () => setOpen(false) })
  }
  enter.current = go; shut.current = () => { if (open) leave() }
  return <>
    <OpenRow title={title} value={value} setting={setting} disabled={disabled} help={help} onOpen={() => go()} />
    <span ref={anchor} hidden />
    {/* Its events bubble through this row in React, not through the layer's element: Esc is caught here. */}
    {open && host.slot && createPortal(<div className="b-layer-content" onKeyDown={event => {
      if (event.key !== 'Escape') return
      event.preventDefault(); event.stopPropagation(); latest.current(); setReturning(true)
    }}>{children}</div>, host.slot)}
  </>
}

/**
 * R3-17 (design.md §3.13 F): a page folds its rarely changed rows only when the fold holds at least `foldMin` rows **and**
 * the page, unfolded, would have more than `fitRows` option rows (how many fit without scrolling at the smallest page
 * area: the list is 484 tall at most, a row 52). Folding one to three rows, or folding on a page with room, hides
 * something for nothing.
 */
export const fitRows = 9
export const foldMin = 4
export const folds = (rare: number, pageRows: number) => rare >= foldMin && pageRows > fitRows

/**
 * The rarely changed rows of a group (「更多」), placed where they are: folded (one layer in under a `SettingsColumn` with
 * `context`, else an expander) when `folds` says so, otherwise listed last under a small group heading. The page says which
 * rows are rare and how many option rows it has; the block decides.
 * `count`: how many rare rows there are. `pageRows`: every option row on the page, these included (omitted: the page fits).
 */
export function RareRows({ setting, count, pageRows = 0, children }: { setting?: string; count: number; pageRows?: number; children: ReactNode }) {
  const host = useContext(HostContext)
  if (count <= 0) return null
  if (!folds(count, pageRows)) return <OptionGroup title={t('settings.rare.title')}>{host ? children : <Rows>{children}</Rows>}</OptionGroup>
  return host ? <LayerRow setting={setting} title={t('settings.more.title')}><Rows>{children}</Rows></LayerRow>
    : <More label={t('settings.more.label', { count })}><Rows>{children}</Rows></More>
}
