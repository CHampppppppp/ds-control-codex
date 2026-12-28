// UNIFY · 行、卡片、芯片条、页面布局（docs/ui-rules.md §积木）。页面布局只有三种：ListDetail、CardGrid、SettingsColumn。
import { forwardRef, useEffect, useLayoutEffect, useRef, type CSSProperties, type ReactNode, type Ref, type RefObject } from 'react'
import { AddButton, DeleteButton, RenameButton } from './buttons'
import { useHelp, type HelpTopic } from './help'
import { slabOf, useSlabGeometry, type SlabPlace } from './Slab'
import { ContextPanel, SlabBoard, boardListWidth, type ContextItem, type SlabBoardProps } from './context'
import { LayerHost, OptionList } from './options'
import { edgeAt, restSlab, type SlabFrame, type SlabGeometry } from './slabGeometry'
import { ReachBands, splitAt, type Split } from './edgeRoom'
import { listDetailPrototype, readingMeasure, readingSplit, refuse, timetableSplit } from './prototypes'

/** One hint line under a control or a card head. One sentence. */
export const Hint = ({ children, tone }: { children: ReactNode; tone?: 'warning' }) => <p className="b-hint" data-tone={tone}>{children}</p>
/** A field's error from the app's validation. */
export const FieldError = ({ children }: { children: ReactNode }) => children ? <small role="alert" className="b-error">{children}</small> : null

/** What just happened, or what went wrong: one line, announced. */
export const Notice = ({ children, tone }: { children: ReactNode; tone?: 'error' }) => children ? <p className="b-notice" data-tone={tone} role={tone === 'error' ? 'alert' : 'status'}>{children}</p> : null
/** A few controls side by side, wrapping when there is no room (a name and its buttons, a toolbar under a card). */
export const Inline = ({ children, label, spread, end, tight }: { children: ReactNode; label?: string
  /** A word and its control: never on two lines (「L2」 and its dropdown). */
  tight?: boolean
  /** First on the left, the rest pushed to the right. */
  spread?: boolean
  /** SHAPE-07: controls kept together at the right end, after the rest has wrapped (a dropdown and its button). */
  end?: ReactNode }) => <div className="b-inline" role={label ? 'group' : undefined} aria-label={label} data-spread={spread || undefined} data-tight={tight || undefined}>
  {children}{end && <span className="b-inline-end">{end}</span>}</div>
/** SHAPE-07: a word in a row of `Inline`, in the legend's size: what the row is (「议题」), or whose the marks after it are. */
export const InlineName = ({ children }: { children: ReactNode }) => <span className="b-inline-name">{children}</span>

/** A few steps to follow, in order (a guided install). */
export const Steps = ({ title, items }: { title?: ReactNode; items: readonly ReactNode[] }) => <div className="b-steps">
  {title && <strong>{title}</strong>}
  <ol>{items.map((item, index) => <li key={index}>{item}</li>)}</ol>
</div>

/**
 * Rows of one settings group. All rows of a `Rows` switch between label-beside and label-above together, at one
 * width of the container; a row never changes its own layout because its text got longer.
 */
export const Rows = ({ children, label, titleWidth }: { children: ReactNode; label?: string
  /** The title column's width in px, when every title is short (a key and how it is pressed) and the usual 40% leaves a gap. */
  titleWidth?: number }) =>
  <div className="b-rows" role={label ? 'group' : undefined} aria-label={label} style={titleWidth ? { ['--b-row-title' as string]: `${titleWidth}px` } : undefined}>{children}</div>

/** Title (with an optional small range) + control + optional hint line. */
export function Row({ title, range, hint, error, children, setting, mark, mirror, help, wide }: {
  title: ReactNode; range?: ReactNode; hint?: ReactNode; error?: ReactNode; children: ReactNode
  /** The configuration path it edits (`data-setting`), for tests and deep links. */
  setting?: string
  /** After the control: an override mark, a 「只在 Global」 note. */
  mark?: ReactNode
  /** Title on the right, control and hint right-aligned on the left: rows to the left of a picture they point into. */
  mirror?: boolean
  /** Its help layer: Options on its control, or the ? after its title. */
  help?: HelpTopic
  /** FIX-1208: the control under the title, the row's whole width (a rack of themes, wider than the value column). */
  wide?: boolean
}) {
  const helping = useHelp<HTMLDivElement>(help, typeof title === 'string' ? title : undefined)
  return <div ref={helping.ref} className="b-row" data-setting={setting} data-mirror={mirror || undefined} data-wide={wide || undefined} {...helping.attrs}>
    <span className="b-row-title">{title}{helping.button}{range !== undefined && <small>{range}</small>}</span>
    <span className="b-row-control">{children}{mark}</span>
    {hint && <span className="b-row-hint">{hint}</span>}
    {error && <FieldError>{error}</FieldError>}
    {helping.layer}
  </div>
}

/** REFIT (design.md §3.12 形): a card whose content is up to this high is a filled block; with more it is 「开着的」: a
 *  head strip and its content on the surface under it. SHAPE-03 (§3.17): both are straight, so the form is the content's
 *  height alone (head, body, foot and the gaps between), the same in both forms. */
export const cardForm = { openAbove: 288 } as const
/** Switches a card's form by its content's height. */
function useCardForm(card: RefObject<HTMLElement | null>) {
  useLayoutEffect(() => {
    const element = card.current
    if (!element || typeof ResizeObserver !== 'function') return
    const content = () => {
      const parts = [...element.children].filter((child): child is HTMLElement => child instanceof HTMLElement && child.offsetParent !== null)
      const gap = parseFloat(getComputedStyle(element).rowGap) || 0
      return parts.reduce((sum, part) => sum + part.offsetHeight, 0) + gap * Math.max(0, parts.length - 1)
    }
    const measure = () => {
      // Cards side by side in a grid all take one form, the open one (a row of strips with their content under them).
      // Not a card at all: something standing on the slab by itself (the confirmation's trial, `data-stage`), or inside a
      // moment, which draws it in its own colours (B11).
      const bare = element.hasAttribute('data-stage') || !!element.parentElement?.closest('.b-moment')
      const open = !bare && (!!element.parentElement?.closest('.b-card-grid') || content() > cardForm.openAbove)
      if (bare) element.dataset.form = 'bare'
      else if (open) element.dataset.form = 'open'; else delete element.dataset.form
    }
    measure()
    const watch = new ResizeObserver(measure)
    watch.observe(element)
    for (const child of element.children) watch.observe(child)
    return () => watch.disconnect()
  }, [card])
}

/** Head (name + one line) / body / foot (actions). */
export const Card = forwardRef<HTMLElement, {
  title?: ReactNode; hint?: ReactNode
  /** In the head, on the right (a switch, a delete button). */
  actions?: ReactNode
  foot?: ReactNode; children?: ReactNode
  /** The accessible name when `title` is not plain text. */
  label?: string
  /** In a `CardGrid`: takes the whole row (an opened card). */
  wide?: boolean
  as?: 'section' | 'article' | 'li' | 'div' | 'fieldset'
  /** The page's own name for it (what its CSS and tests find it by); the card's look stays the block's. */
  className?: string
  /** For an animation library that moves the card (`motion.create(Card)`); not for styling it. */
  style?: CSSProperties
  /** The help of the whole card: Options anywhere in it that has none of its own, or the ? after its title. */
  help?: HelpTopic
} & Record<`data-${string}`, string | boolean | undefined>>(({ title, hint, actions, foot, children, label, wide, as: Tag = 'section', className, help, ...rest }, ref) => {
  const name = label ?? (typeof title === 'string' ? title : undefined)
  const helping = useHelp(help, name)
  const both = (node: HTMLElement | null) => { helping.ref.current = node; if (typeof ref === 'function') ref(node); else if (ref) ref.current = node }
  useCardForm(helping.ref)
  return <Tag ref={both as Ref<never>} className={className ? `b-card ${className}` : 'b-card'} aria-label={name} data-wide={wide || undefined} {...helping.attrs} {...rest}>
    {(title || hint || actions || help) && <header className="b-card-head">
      <div>{title && <h3>{title}{helping.button}</h3>}{hint && <Hint>{hint}</Hint>}</div>
      {(actions || (help && !title)) && <div className="b-card-actions">{!title && helping.button}{actions}</div>}
    </header>}
    {children && <div className="b-card-body">{children}</div>}
    {foot && <footer className="b-card-foot">{foot}</footer>}
    {helping.layer}
  </Tag>
})
Card.displayName = 'Card'

/** A row of things to switch between, with new / rename / delete (several wheels, several profiles). */
export function ChipBar<T extends string>({ label, items, value, onChange, onAdd, addLabel, onRename, renameLabel, onDelete, deleteLabel, extra, canDelete = true, canAdd = true }: {
  label: string
  /** `badge`: a small mark after the name (「前台」, how it opens). The name stays a string, so 「删除 <name>」 keeps working. */
  items: readonly { id: T; name: ReactNode; badge?: ReactNode; title?: string }[]
  value: T; onChange: (id: T) => void
  onAdd?: () => void; addLabel?: ReactNode; onRename?: () => void; onDelete?: () => void; canDelete?: boolean
  /** The accessible names of the pencil and the bin, when 「重命名 <name>」 / 「删除 <name>」 is not what they do. */
  renameLabel?: string; deleteLabel?: string
  /** False greys out the add button (the list is full). */
  canAdd?: boolean
  /** After the buttons (a scope switch). */
  extra?: ReactNode
}) {
  const current = items.find(item => item.id === value)
  const of = typeof current?.name === 'string' ? current.name : undefined
  return <div className="b-chips" role="toolbar" aria-label={label}>
    {items.map(item => <button key={item.id} type="button" className="b-chip" aria-pressed={item.id === value} title={item.title} onClick={() => onChange(item.id)}>
      {item.name}{item.badge !== undefined && item.badge !== null && <> <small className="b-chip-badge">{item.badge}</small></>}</button>)}
    {onAdd && <AddButton disabled={!canAdd} onClick={onAdd}>{addLabel}</AddButton>}
    {onRename && <RenameButton of={of} label={renameLabel} onClick={onRename} />}
    {onDelete && <DeleteButton of={of} label={deleteLabel} disabled={!canDelete} onClick={onDelete} />}
    {extra && <span className="b-chips-extra">{extra}</span>}
  </div>
}

// ---------- 页面布局：只有这三种 ----------

/**
 * 左清单右详情（PADUI 规则 3）。`list` is walked with ↑ ↓; ✕ goes into `detail`; ○ in the detail comes back to the list's
 * open row (the `OpenRow` marked `current`, else the list's first stop) — the engine reads `data-pad-list` / `data-pad-detail`.
 */
export function ListDetail({ list, detail, bar, listWidth, detailOn, detailSide, listShare, detailFoot }: { list: ReactNode; detail: ReactNode; bar?: ReactNode; listWidth?: number
  /** REFIT (design.md §3.12 面): the detail stands on the slab (the page puts the slab there with `listDetailSlab`), so it
   *  takes the slab's colours, and the gutter between the two columns is as wide as the slab's leaning edge needs.
   *  ST-01 (STAGE 纸面阅读): `'paper'`: no slab (the page moves it off the page, `useSlab(noSlab)`); the list is a shaded column, the detail
   *  a reading column on the paper whose lines stop at `readingMeasure`; both scroll inside themselves. */
  detailOn?: 'slab' | 'paper'
  /** ST-01 (STAGE 时间表): `'start'`: the detail on the slab comes first (left), the list after it on the paper. With
   *  `detailOn="slab"`; the page puts the slab with `timetableSlab(listShare)`. Default `'end'`, as before. */
  detailSide?: 'end' | 'start'
  /** ST-01: the list's share of the stage, for 纸面阅读 (default 0.28) and 时间表 (default 0.4), 0.2–0.6. Not with `listWidth`.
   *  UI-0.6.1: also with `detailOn="slab"` and the detail at the end (宏), so the two sides stay in balance as the window
   *  widens; the page puts the slab with `listDetailSlab({ share })`. */
  listShare?: number
  /** ST-01: under the detail, pinned to the bottom of its pane, never scrolled away (a player under the text). */
  detailFoot?: ReactNode }) {
  const geometry = useSlabGeometry()
  const shape = listDetailPrototype({ listWidth, listShare, detailOn, detailSide })
  refuse(shape.problem)
  const prototype = shape.prototype
  // SHAPE-02 (§3.17 文字列全直): the slab's place is solved (`listDetailSplit`): two straight columns, the edge between them
  // in a gap of 留白, the band it travels, 留白. When the detail cannot keep its smallest width, the page stacks.
  const split = prototype === 'timetable' ? geometry ? timetableSplit(geometry.frame, geometry.right.k, listShare) : undefined
    : prototype === 'reading' ? undefined
    : detailOn && geometry && (listWidth ?? listShare) ? listDetailSplit(listWidth ?? { share: listShare! }, geometry.frame, geometry.left.k) : undefined
  const reading = prototype === 'reading' ? readingSplit(geometry?.frame ?? { width: window.innerWidth, height: window.innerHeight }, listShare) : undefined
  const stacked = split === null || reading === null
  const style = split ? { ['--b-list' as string]: `${Math.round(split.rows)}px`, ['--b-list-gap' as string]: `${Math.round(split.apart)}px` }
    : reading ? { ['--b-list' as string]: `${reading.list}px`, ['--b-list-gap' as string]: `${reading.gap}px`, ['--b-measure' as string]: `${readingMeasure}px` }
    : listWidth ? { ['--b-list' as string]: `${listWidth}px` } : undefined
  const listPane = useRef<HTMLDivElement>(null), detailPane = useRef<HTMLDivElement>(null)
  const panes = !!detailOn && !stacked
  usePaneHeight(panes, listPane); usePaneHeight(panes, detailPane)
  const surface = stacked || detailOn === 'paper' ? undefined : detailOn
  return <div className="b-layout b-list-detail" data-layout="list-detail" data-prototype={prototype} data-panes={panes ? '' : undefined} data-stacked={stacked || undefined} style={style}>
    {split && <ReachBands pane={listPane} edge={prototype === 'timetable' ? 'r' : 'l'} />}
    {bar && <div className="b-layout-bar">{bar}</div>}
    <div ref={listPane} className="b-list-detail-list" data-pad-list="">{list}</div>
    <div ref={detailPane} className="b-list-detail-detail" data-pad-detail="" data-surface={surface}>
      {detail}
      {detailFoot && <div className="b-list-detail-foot">{detailFoot}</div>}
    </div>
  </div>
}
/** Room kept between a pane's end and the bottom bar (48, fixed to the window). */
const paneBelow = 48 + 16
/**
 * REFIT (design.md §3.12 面): a page on the slab does not scroll as a whole: the slab is as tall as the page area, and
 * what went below it would be on the paper in the slab's colours. Each column scrolls inside itself instead, down to the
 * bottom bar (as the settings' list does, `OptionList`).
 */
export function usePaneHeight(on: boolean, pane: RefObject<HTMLElement | null>, below = paneBelow) {
  useLayoutEffect(() => {
    const element = pane.current
    if (!on || !element) return
    const fit = () => element.style.setProperty('--b-pane', `${Math.max(200, Math.round(window.innerHeight - element.getBoundingClientRect().top - window.scrollY - below))}px`)
    fit()
    window.addEventListener('resize', fit)
    const watch = typeof ResizeObserver === 'function' ? new ResizeObserver(fit) : null
    if (element.parentElement) watch?.observe(element.parentElement)
    return () => { window.removeEventListener('resize', fit); watch?.disconnect(); element.style.removeProperty('--b-pane') }
  }, [on, pane, below])
}
/** Clear room on each side of the slab's edge where it passes between a list and its detail. */
export const listDetailGutter = 24
/** The detail's smallest width (an editor, a card) before a list-and-detail page stacks; and the width it wants.
 *  ST-01: the same number as `prototypeMin.detail` (blocks/prototypes.ts, where every page prototype's minimum lives). */
export const detailMin = 320, detailWant = 400
/** The list beside a detail on the slab: its width in px, or its share of the room the two have. */
export type ListSize = number | { share: number }
/**
 * §3.13 A.5: where a `ListDetail detailOn="slab"` page's slab edge stands. The list (`list`, its narrowest
 * row, from the stage's 16 of side room) and the detail (to the stage's other side) share the page; null: stacked.
 * The detail keeps the width it wants (`detailWant`) before the list takes its share.
 */
export function listDetailSplit(list: ListSize, frame: SlabFrame, k: number): Split | null {
  const stage = Math.min(frame.width, 1440), from = (frame.width - stage) / 2 + 16
  const listWidth = typeof list === 'number' ? list : Math.round((stage - 32 - 2 * listDetailGutter - Math.abs(k) * frame.height) * list.share)
  // A list asked narrower than the usual 240 (PF-01's profiles, 220 / 190) keeps its own width as its floor.
  return splitAt({ from, to: from + stage - 32, band: Math.abs(k) * frame.height, rowsSide: 'before', rowsWant: listWidth, rowsMin: Math.min(240, listWidth), hardWant: detailWant, hardMin: detailMin })
}
/**
 * Where a `ListDetail detailOn="slab"` page puts the slab (`listDetailSplit`); parked off the right when the page stacks.
 * Make it once per page (outside the render): a slab place is compared by identity.
 */
export const listDetailSlab = (list: ListSize): SlabPlace => (frame, lean) => {
  const split = listDetailSplit(list, frame, lean.l)
  return split ? { l: split.at, r: null, at: frame.height / 2 } : restSlab(frame, lean.l)
}

/** The groups beside an aside on the slab: at least this wide before the aside gives way. */
export const asideMin = 420
/**
 * §3.13 A.5: where a `SettingsColumn asideOn="slab"` page's slab edge stands: the aside (hard, `asideWidth`
 * wanted, at least `asideMin`) from the stage's left, the groups taking the rest (narrowest row at least 240).
 */
export function asideSplit(asideWidth: number, frame: SlabFrame, k: number): Split | null {
  const stage = Math.min(frame.width, 1440), from = (frame.width - stage) / 2 + 16
  return splitAt({ from, to: from + stage - 32, band: Math.abs(k) * frame.height, rowsSide: 'after', rowsWant: Infinity, hardWant: asideWidth, hardMin: Math.min(asideMin, asideWidth) })
}
/** Where a `SettingsColumn asideOn="slab"` page puts the slab; parked when it stacks. Make it once per page. */
export const asideSlab = (asideWidth: number): SlabPlace => (frame, lean) => {
  const split = asideSplit(asideWidth, frame, lean.r)
  return split ? { l: null, r: split.at, at: frame.height / 2 } : restSlab(frame, lean.l)
}

/** 卡片网格（照提醒页）：cards fill the width at a minimum size; an opened card (`wide`) takes the whole row. */
export function CardGrid({ children, bar, min = 260, label, as: Tag = 'div' }: { children: ReactNode; bar?: ReactNode; min?: number; label?: string; as?: 'div' | 'ul' }) {
  return <div className="b-layout b-card-grid-page" data-layout="card-grid">
    {bar && <div className="b-layout-bar">{bar}</div>}
    <Tag className="b-card-grid" aria-label={label} style={{ ['--b-card-min' as string]: `${min}px` }}>{children}</Tag>
  </div>
}

/**
 * TASTE-505: how wide the aside column must be for its middle to sit on the slab's middle, at height `y` (page frame
 * coordinates: the aside's own middle, so a leaning edge is met where the wheel is). `stage`: where the slab's page frame
 * is on screen (its left and its scale, screen px per frame px); `layout`: where the layout starts and how wide it is.
 * Null when the slab's middle is left of the layout. At most 60% of the layout.
 */
export function slabAsideWidth(geometry: Pick<SlabGeometry, 'left' | 'right' | 'frame'>, y: number, stage: { left: number; scale: number }, layout: { left: number; width: number }): number | null {
  const { frame } = geometry
  const from = Math.max(0, edgeAt(geometry.left, y, frame.height)), to = Math.min(frame.width, edgeAt(geometry.right, y, frame.height))
  const middle = stage.left + stage.scale * (from + to) / 2
  const width = 2 * (middle - layout.left)
  return width > 0 ? Math.round(Math.min(width, layout.width * 0.6)) : null
}

/** Keeps the aside column centred on the slab (`asideAlign="slab"`) as the window, the slab or the theme change. */
function useSlabAside(on: boolean, layout: RefObject<HTMLDivElement | null>) {
  const geometry = useSlabGeometry()
  useEffect(() => {
    const element = layout.current, slab = element && slabOf(element)
    if (!on || !element || !geometry || !slab) return
    const place = () => {
      const box = element.getBoundingClientRect(), stage = slab.getBoundingClientRect()
      const aside = element.querySelector(':scope > .b-settings-aside')?.getBoundingClientRect()
      if (!box.width || !stage.width || !aside) return
      const scale = stage.width / geometry.frame.width, y = (aside.top + aside.height / 2 - stage.top) / scale
      const width = slabAsideWidth(geometry, y, { left: stage.left, scale }, { left: box.left, width: box.width })
      if (width === null) element.style.removeProperty('--b-aside'); else element.style.setProperty('--b-aside', `${width}px`)
    }
    place()
    const watch = typeof ResizeObserver === 'function' ? new ResizeObserver(place) : null
    watch?.observe(element)
    // A page slides in when it turns (a transform): measure again once it has arrived.
    const arrived = (event: Event) => { if (event.target instanceof Node && event.target.contains(element)) place() }
    document.addEventListener('animationend', arrived)
    return () => { watch?.disconnect(); document.removeEventListener('animationend', arrived) }
  }, [on, layout, geometry])
}

/** 设置列（照技能轮设置页）：groups of rows, filling the width in as many columns as fit. */
export function SettingsColumn({ children, bar, aside, asideWidth, asideAlign, asideOn, context, board, name }: { children: ReactNode; bar?: ReactNode
  /** TASTE-507 「选项 + 情境」: one list of option rows (`OptionGroup`, `LayerRow`) on the paper and, on the slab, the context
   *  panel for the row the focus is on — these are its items, by `setting`. */
  context?: Record<string, ContextItem>
  /** With `context`: a square board on the slab in place of the context panel (多机切换's wheel of computers), the list
   *  beside it narrower; the page moves the slab with `useSlab(boardListSlab)`. The item's words go in a line under it. */
  board?: SlabBoardProps
  /** With `context`: the page's name, which a layer's way back shows (「‹ 手柄」). */
  name?: string
  /** A fixed-width column on the left (the wheel itself, a preview). */
  aside?: ReactNode
  /** Its width in px when the usual 376 is too small (a large preview); never more than 60% of the page. */
  asideWidth?: number
  /** `'slab'`: the aside's middle sits on the slab's middle (the wheel on its slab); the column is as wide as that needs. */
  asideAlign?: 'slab'
  /** R3-03: the aside is a hard block on the slab from the left (the workshop's bench; the page puts the slab with
   *  `asideSlab`): the slab's edge is solved between it and the groups, a straight column clear of the edge. */
  asideOn?: 'slab' }) {
  const ref = useRef<HTMLDivElement>(null)
  useSlabAside(!!aside && asideAlign === 'slab', ref)
  const geometry = useSlabGeometry()
  const split = aside && asideOn && geometry ? asideSplit(asideWidth ?? 376, geometry.frame, geometry.right.k) : undefined
  if (context) return <div ref={ref} className="b-layout b-settings" data-layout="settings" data-context="" style={board && { ['--settings-list' as string]: `${boardListWidth}px` }}>
    {bar && <div className="b-layout-bar">{bar}</div>}
    <OptionList><LayerHost name={name ?? ''}>{children}</LayerHost></OptionList>
    {board ? <SlabBoard items={context} {...board} /> : <ContextPanel items={context} />}
  </div>
  return <div ref={ref} className="b-layout b-settings" data-layout="settings" data-aside={aside ? '' : undefined} data-aside-align={aside ? asideAlign : undefined}
    data-stacked={split === null || undefined}
    style={split ? { ['--b-aside' as string]: `${Math.round(split.hard)}px`, columnGap: Math.round(split.apart) }
      : aside && asideWidth ? { ['--b-aside' as string]: `min(${asideWidth}px, 60%)` } : undefined}>
    {bar && <div className="b-layout-bar">{bar}</div>}
    {aside && <div className="b-settings-aside">{aside}</div>}
    <div className="b-settings-groups">{children}</div>
  </div>
}
