// R3-04 · 片 (design.md §3.13 B): a solid sheet of the page's own ground and ink, square, one layer up (`--cast-1`), for
// what is to be read or written on the slab, the bottom bar or a drawer. Text longer than six lines, anything editable,
// a curve or a chart's ground, a thumbnail: on the slab they go on a sheet, never straight on the slab's colour.
//
// The input blocks put themselves on a sheet when they stand on a slab, the bar or a drawer (sheet.css reads
// `data-surface`); the page does not choose. `Sheet` is for the rest: a custom editor's ground, a long text to read.
// On the page's ground it is no sheet: the ground is paper already.
import type { ReactNode } from 'react'
import './sheet.css'

export type Surface = 'slab' | 'bar' | 'drawer' | 'sheet' | 'paper'

export function Sheet({ children, tight, label, className }: {
  children: ReactNode
  /** No inner margin: the content draws to the sheet's edge (a canvas, a thumbnail). */
  tight?: boolean
  label?: string
  className?: string
}) {
  return <div className={`b-sheet ${className ?? ''}`} data-surface="sheet" data-tight={tight || undefined} role={label ? 'group' : undefined} aria-label={label}>{children}</div>
}
