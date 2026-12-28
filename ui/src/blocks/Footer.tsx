// TASTE-207 · 底栏和草稿条 (design.md §3.5): the one place in the app where keys are shown. 48 high, the bar colour,
// across the whole window. Right: what the focused control can do now (the pad engine works it out from the focus;
// nothing here is written per page). Left: the draft — a block of 光 「△ 应用 N 处修改」 while there are unapplied
// changes — or, for a moment after a change that took effect at once, 「已生效 … △ 撤销」.
import type { ReactNode } from 'react'
import type { Hint } from '../pad/controls'
import { KeyGlyph, KeyText } from '../components/input-icons/KeyGlyph'
import { Slice } from './slice'
import { t } from '../i18n'
import './footer.css'

export interface FooterDraft {
  /** How many changes are waiting; 0 hides the block. */
  count: number
  busy?: boolean
  /** Whether △ applies them on this page (the draft pages: 键位、宏、装备栏). Shows the △ glyph on the block. */
  primary?: boolean
  onApply: () => void
  /** R3-08: what the block says instead of 「应用 N 处修改」 (「样张穿着 酸雨，还没换上」). */
  text?: string
}

export interface FooterUndo { label: string; onUndo: () => void }

export interface FooterProps {
  /** The focused control's keys, at most five. */
  hints: readonly Hint[]
  /** Why the focused control cannot be used, or the note of a practice field / free cursor. */
  note?: { text: string; tone?: 'warn' } | null
  /** Shown on the right when no control has the focus yet. */
  idle?: string | null
  draft?: FooterDraft | null
  undo?: FooterUndo | null
  /** What the last operation said (「已存随手记…」): on the left end when there is no draft and nothing to undo. */
  said?: string | null
  /** In the page flow instead of fixed to the window's bottom edge (the showcase). */
  inline?: boolean
}

function Key({ glyph, children }: { glyph: Hint[0]; children: ReactNode }) {
  return <span className="b-footer-key"><KeyGlyph glyph={glyph} /><span>{children}</span></span>
}

const draftText = (draft: FooterDraft) => draft.busy ? t('footer.applying.status') : draft.text ?? t('footer.apply.action', { count: draft.count })

export function Footer({ hints, note, idle, draft, undo, said, inline }: FooterProps) {
  return <footer className="b-footer" data-surface="bar" data-inline={inline || undefined} aria-label={t('pad.hints.label')} data-pad-skip="">
    <div className="b-footer-left">
      {draft && draft.count > 0
        ? <button type="button" className="b-footer-draft" data-pad-draft="" disabled={draft.busy} onClick={draft.onApply} aria-label={draftText(draft)}>
          <Slice fill="acid">{draft.primary && <KeyGlyph glyph="primary" />}<span>{draftText(draft)}</span></Slice>
        </button>
        : undo && <span className="b-footer-undo" role="status">
          <span className="b-footer-quiet">{t('undo.applied.status')}</span><span>{undo.label}</span>
          <button type="button" onClick={undo.onUndo}><KeyGlyph glyph="primary" /><span>{t('undo.action')}</span></button>
        </span> || (said ? <span className="b-footer-said" role="status">{said}</span> : null)}
    </div>
    <div className="b-footer-right">
      {note && <span className="b-footer-note" data-tone={note.tone} role={note.tone ? undefined : 'status'}><KeyText text={note.text} /></span>}
      {hints.map(([glyph, label]) => <Key key={glyph + label} glyph={glyph}>{label}</Key>)}
      {!hints.length && !note && idle && <span className="b-footer-quiet">{idle}</span>}
    </div>
  </footer>
}
