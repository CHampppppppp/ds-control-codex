// R3-08 · 衣架 (design.md §3.13 D, E; mock-theme.html `.rack`). A row of themes, one swatch each, every swatch leaning by
// its own theme's angle: 底 with a slab of 板 and marks of 字, 光 and 警. The one being looked at is a slice of 光 (the
// focus look); the one being worn has a dot by its name. The last places are actions: 「新的一套」 and 「随机」 (TASTE-606)
// in 工坊 › 主题, 「去工坊调」 on the keys page (R3-09). One row, never wrapping: past the end it scrolls.
//
// `onLook` runs as the focus (or the mouse) comes to a theme; `onPick` on ✕ / a click. 工坊 looks on focus and wears on
// 「用这套」; the keys page wears on focus (R3-09).
// TB-03 (design.md §3.14.6) · `column`: 工坊 › 主题's right rail. The end actions are pinned on top (「随机」「新的一套」), and
// under them only the themes scroll, one a row, each with a small word after its name (「在用」「没存」).
// ST-03 (STAGE design.md §3.2, approved-theme.png) · `shelf`: 工坊 › 主题's rack under the sample. One row of 微缩样章 (each
// theme's own slant, chosen wedge, text and notice), in two groups (预设, 自己的), scrolling sideways and following the
// focus; the end action (「新的一套」) pinned at its right end, never scrolled away. As many themes as there are.
import { Plus } from 'lucide-react'
import { useLayoutEffect, useRef, type ReactNode } from 'react'
import { derive, lean, type Theme } from '../theme'
import './themeRack.css'

export interface RackTheme { id: string; name: string; theme: Theme
  /** TB-03: a small word after the name in a column or on a shelf (「在用」「没存」). */
  note?: string
  /** ST-03: the group it is in on a shelf (「预设」「自己的」); consecutive themes of one group stand together. */
  group?: string }
/** An action at the end of the rack (新的一套 · 随机 · 去工坊调). */
export interface RackEnd { label: string; icon?: ReactNode; onPress: () => void }

/** A theme in small, leaning by its own angle. Content colours: it paints that theme's values, not the page's. */
export function RackSwatch({ theme }: { theme: Theme }) {
  const d = derive(theme), k = lean(theme.angle).l, H = 30, W = 56
  const shift = 0.5 * H * k, wide = W - Math.abs(2 * shift)
  // A parallelogram the swatch's height, leaning like the theme's slab; the slab in its left half.
  const at = (x: number, y: number) => `${(x + Math.abs(shift) + k * (H / 2 - y)).toFixed(1)},${y}`
  const box = (x0: number, x1: number) => [at(x0, 0), at(x1, 0), at(x1, H), at(x0, H)].join(' ')
  return <svg className="b-rack-swatch" viewBox={`0 0 ${W} ${H}`} aria-hidden="true">
    <polygon points={box(0, wide)} fill={d.paper} stroke={d.rule} />
    <polygon points={box(0, wide * 0.46)} fill={d.slabFill} stroke={d.tex === 'flat' ? 'none' : d.slab} />
    <rect x={Math.abs(shift) + wide * 0.5 + 2} y={6} width={wide * 0.3} height={3} fill={d.ink} />
    <rect x={Math.abs(shift) + wide * 0.5 + 2} y={13} width={wide * 0.2} height={5} fill={d.acid} />
    <rect x={Math.abs(shift) + wide * 0.5 + 2} y={21} width={wide * 0.12} height={4} fill={d.alert} />
  </svg>
}

/** ST-03 · 微缩样章: a theme in small as its sample looks — the slab at the theme's lean, the fan with its chosen wedge in
 *  光, lines of 字 and a dot of 警. Content colours: it paints that theme's values, not the page's. */
export function RackMiniature({ theme }: { theme: Theme }) {
  const d = derive(theme), k = lean(theme.angle).l, W = 116, H = 48, edge = 58, shift = k * H / 2
  return <svg className="b-rack-swatch" data-mini="" viewBox={`0 0 ${W} ${H}`} aria-hidden="true">
    <rect width={W} height={H} fill={d.paper} />
    <path d={`M0 0H${(edge + shift).toFixed(1)}L${(edge - shift).toFixed(1)} ${H}H0Z`} fill={d.slabBase} stroke={d.tex === 'flat' ? 'none' : d.slab} />
    <g transform="translate(28 24)" fill="none" strokeWidth="8">
      <circle r="13" stroke={d.onSlab2} strokeDasharray="11.5 2.11" />
      <path d="M-6 -13Q0 -16 6 -13" stroke={d.acid} />
    </g>
    <path d="M74 13h23M74 23h31M74 33h18" fill="none" stroke={d.ink} strokeWidth="3" />
    <circle cx="105" cy="13" r="3" fill={d.alert} />
    <rect width={W} height={H} fill="none" stroke={d.rule} />
  </svg>
}

export function ThemeRack({ label, themes, looking, worn, onLook, onPick, end, column, shelf }: {
  label: string
  themes: readonly RackTheme[]
  /** The one being looked at (pressed). */
  looking: string
  /** The one being worn (a dot by its name). */
  worn: string
  onLook: (id: string) => void
  onPick: (id: string) => void
  /** The last places: actions of their own (新的一套 · 随机 · 去工坊调), in order. */
  end?: RackEnd | readonly RackEnd[]
  /** TB-03: a column (工坊 › 主题's rail): the end actions pinned on top, the themes one a row under them, scrolling. */
  column?: boolean
  /** ST-03: a shelf (工坊 › 主题 under the sample): 微缩样章 in their groups, scrolling sideways; the end actions pinned right. */
  shelf?: boolean
}) {
  const scroller = useRef<HTMLDivElement>(null)
  // On a shelf the one looked at is kept in view (a roll or a new theme lands past the end).
  useLayoutEffect(() => {
    const item = shelf ? scroller.current?.querySelector<HTMLElement>(`[data-theme-id="${looking.replace(/["\\]/g, '\\$&')}"]`) : null
    item?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' })
  }, [shelf, looking, themes.length])
  const item = (item: RackTheme) => <button key={item.id} type="button" className="b-rack-item" data-theme-id={item.id} aria-pressed={item.id === looking}
    data-worn={item.id === worn || undefined} onFocus={() => onLook(item.id)} onMouseEnter={() => onLook(item.id)} onClick={() => onPick(item.id)}>
    {shelf ? <RackMiniature theme={item.theme} /> : <RackSwatch theme={item.theme} />}
    <span title={item.name}>{item.name}</span>
    {(column || shelf) && item.note && <small className="b-rack-note">{item.note}</small>}
  </button>
  const items = themes.map(item)
  const ends = (end === undefined ? [] : 'onPress' in end ? [end] : end).map(action => <button key={action.label} type="button" className="b-rack-item" data-rack-end=""
    onClick={action.onPress}>
    <span className="b-rack-icon" aria-hidden="true">{action.icon ?? <Plus size={22} />}</span>
    <span title={action.label}>{action.label}</span>
  </button>)
  if (shelf) {
    const groups: { name: string | undefined; themes: RackTheme[] }[] = []
    for (const theme of themes) {
      const last = groups.at(-1)
      if (last && last.name === theme.group) last.themes.push(theme); else groups.push({ name: theme.group, themes: [theme] })
    }
    return <div className="b-rack" role="group" aria-label={label} data-shelf="">
      <div ref={scroller} className="b-rack-list">
        {groups.map((group, index) => <div key={`${group.name}-${index}`} className="b-rack-group" role={group.name ? 'group' : undefined} aria-label={group.name}>
          {group.name && <h4 className="b-rack-group-name" aria-hidden="true">{group.name}</h4>}
          <div className="b-rack-group-items">{group.themes.map(item)}</div>
        </div>)}
      </div>
      {ends.length > 0 && <div className="b-rack-ends">{ends}</div>}
    </div>
  }
  if (column) return <div className="b-rack" role="group" aria-label={label} data-column="">
    {ends.length > 0 && <div className="b-rack-ends">{ends}</div>}
    <div className="b-rack-list">{items}</div>
  </div>
  return <div className="b-rack" role="group" aria-label={label}>{items}{ends}</div>
}
