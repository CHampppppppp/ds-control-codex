// R3-07 · 标签 (design.md §3.13 D 「6px 圆角的标签」). A short word that marks a thing: an outline, a soft one on the
// tint, a solid one of 板, and one of 警 (「新」). Round-cornered, the only round small piece besides a switch's knob.
import type { ReactNode } from 'react'
import { ArrowUpRight } from 'lucide-react'
import './tag.css'

export type TagTone = 'line' | 'soft' | 'solid' | 'alert'

export function Tag({ tone = 'soft', inline, open, title, name, children }: { tone?: TagTone
  /** PF-01: inside a line of text (a callout's last line): as tall as the line, so a wrapped line keeps its height. */
  inline?: boolean
  /** SHAPE-07: a mark that opens what it names elsewhere (an issue raised: 「仓库 #号 ↗」). `title` says where. */
  open?: () => void; title?: string
  /** With `open`: its full name, when the mark itself is short (「#128」 after its repository's name). */
  name?: string
  children: ReactNode }) {
  if (open) return <button type="button" className="b-tag" data-tone={tone} data-open="" aria-label={name} title={title} onClick={open}>{children}<ArrowUpRight size={12} aria-hidden="true" /></button>
  return <span className="b-tag" data-tone={tone} data-inline={inline || undefined}>{children}</span>
}

/** Tags side by side. */
export const Tags = ({ children, label }: { children: ReactNode; label?: string }) =>
  <span className="b-tags" role={label ? 'list' : undefined} aria-label={label}>{children}</span>
