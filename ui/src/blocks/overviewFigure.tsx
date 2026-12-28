// TASTE-501 · 总览图 (design.md §3.6, the first of the four page prototypes): the protagonist stands in the middle of the
// slab, the key labels (TASTE-210) stand along its two edges, and under them is the place for what changes the whole
// picture (the keys page's 单按 / 按住 L1 / 长按; later the lights' and triggers' own switches).
//
// The fifth page layout the rules accept, beside ListDetail, CardGrid and SettingsColumn (docs/ui-rules.md §页面布局).
// It positions nothing itself: the figure stands on the slab by its own means (the keys page: TASTE-304), the labels are
// placed in the slab's frame, so this block must not be (or sit in) a positioned box below the page area. It only keeps
// `below` under the labels, however many there are.
import { useLayoutEffect, useRef, type ReactNode } from 'react'
import { slabOf, useSlabGeometry } from './Slab'
import { edgeAt } from './slabGeometry'
import { boardRows, KeyLabels, labelLayout, type KeyLabel } from './keyLabels'
import './overviewFigure.css'

/** How far down the page (the slab's frame) two columns of `rows` labels reach, centred on the pivot `at`. */
export const labelsReach = (at: number, rows: number, row: number = labelLayout.row): number =>
  rows ? Math.max(labelLayout.top, at - rows * row / 2) + rows * row : 0

export function OverviewFigure({ label, figure, left, right, empty, compact, onOpen, onPoint, below, belowLabel, board }: {
  /** The labels' group name for screen readers (「键位总览」). */
  label: string
  /** The protagonist, standing on the slab (the 3D controller, a light, a trigger). */
  figure: ReactNode
  left: readonly KeyLabel[]; right: readonly KeyLabel[]
  /** What a label without an action says (「未设置」). */
  empty: string
  /** Rows 46 apart instead of 52 (a short window). */
  compact?: boolean
  /** Enter / a click on a label: open its editing drawer (TASTE-209). */
  onOpen?: (id: string) => void
  /** The label with the focus or the mouse over it (null: none), so the figure can light the part it names. */
  onPoint?: (id: string | null) => void
  /** Under the labels: what changes the whole picture (a layer switch), and small settings of the figure. */
  below?: ReactNode
  /** The name of the `below` group, when it has one. */
  belowLabel?: string
  /** ST-01 (STAGE 整幅展示): the slab covers the whole page area (the page puts it with `boardSlab()`), the figure stands in
   *  its middle and the labels are two straight columns at the stage's sides, on the slab's colours. */
  board?: boolean
}) {
  const geometry = useSlabGeometry()
  // The board needs the slab over the whole page: an edge on screen would run through a column of labels. Not refused
  // while rendering (the page's slab claim lands a commit later); marked, and walk.test.tsx fails on a mark that stays.
  const uncovered = !!board && !!geometry && (geometry.left.shown || geometry.right.shown)
  const reserve = useRef<HTMLDivElement>(null)
  const row = compact ? labelLayout.compactRow : labelLayout.row
  const count = Math.max(left.length, right.length)
  const layout = board && geometry ? boardRows(geometry.frame.height, geometry.at, count, !!compact) : null
  const reach = geometry ? labelsReach(layout?.at ?? geometry.at, count, layout?.pitch ?? row) : 0
  // Measured after every render: what sits above the page (a notice) moves the page, not the slab.
  useLayoutEffect(() => {
    const element = reserve.current, stage = element?.closest<HTMLElement>('.ds-stage')
    if (!element) return
    element.style.height = ''
    if (!stage) return
    const from = element.getBoundingClientRect().top - stage.getBoundingClientRect().top
    element.style.height = `${Math.max(0, reach - from)}px`
  })
  // R3 checks: `below` stands on the slab, so it is centred on the slab's middle at its own height (at ±20° the slab has
  // moved sideways down there), not on the page's.
  const under = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const element = under.current, slab = element && slabOf(element)
    if (!element) return
    element.style.translate = ''
    if (!geometry || !slab || !geometry.left.shown || !geometry.right.shown) return
    const box = element.getBoundingClientRect(), frame = slab.getBoundingClientRect(), scale = frame.width / geometry.frame.width || 1
    const y = (box.top + box.height / 2 - frame.top) / scale, height = geometry.frame.height
    const middle = frame.left + scale * (edgeAt(geometry.left, y, height) + edgeAt(geometry.right, y, height)) / 2
    element.style.translate = `${Math.round(middle - (box.left + box.width / 2))}px 0`
  })
  return <div className="b-overview" data-layout="overview" data-prototype={board ? 'board' : undefined} data-uncovered={uncovered || undefined}>
    {figure}
    <KeyLabels label={label} left={left} right={right} empty={empty} compact={compact} onOpen={onOpen} onPoint={onPoint} board={board} />
    <div ref={reserve} className="b-overview-reserve" aria-hidden="true" />
    {below && <div ref={under} className="b-overview-below" data-surface="slab" role={belowLabel ? 'group' : undefined} aria-label={belowLabel}>{below}</div>}
  </div>
}
