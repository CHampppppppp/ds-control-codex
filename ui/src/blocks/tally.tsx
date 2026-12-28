// TASTE-214 · 分档计数。How often each value has come up (the dice's score, TASTE-306): one bar per value, as tall as its
// share of the most-seen one, its count above it and its name under it. The bars are 板 unless the thing counted has a
// colour of its own (a gem's facets: design.md §3.10 「自带色」).
import { t } from '../i18n'

export function Tally({ label, columns, color }: {
  label: string
  columns: readonly { label: string; count: number
    /** This bar's own colour (自带色). */
    color?: string }[]
  /** Every bar's own colour (自带色), when the thing counted has one. Default 板. */
  color?: string
}) {
  const most = Math.max(1, ...columns.map(column => column.count))
  return <ul className="b-tally" aria-label={label} style={color ? { ['--b-tally' as string]: color } : undefined}>
    {columns.map(column => <li key={column.label} aria-label={t('tally.item.label', { label: column.label, count: column.count })}>
      <span className="b-tally-count" aria-hidden="true">{column.count}</span>
      <span className="b-tally-track" aria-hidden="true"><i style={{ height: `${column.count / most * 100}%`, ...(column.color ? { background: column.color } : {}) }} /></span>
      <span className="b-tally-label" aria-hidden="true">{column.label}</span>
    </li>)}
  </ul>
}
