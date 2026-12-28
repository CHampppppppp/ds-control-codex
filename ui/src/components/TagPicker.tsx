// Design VOICE R7 / §9: tags as toggle chips, the last of them 「新标签」 for a new one (M2). Shared by the review window and the notes tab.
import { ToggleChips } from '../blocks'
import { t } from '../i18n'

export function TagPicker({ known, value, onChange, label = t('memo.tag.label'), add = true, line }: { known: string[]; value: string[]; onChange: (tags: string[]) => void; label?: string; add?: boolean
  /** MP-01: one line that scrolls sideways instead of wrapping (随手记's panel). */
  line?: boolean }) {
  // The field is a draft: confirming it (Enter, leaving it, ✕) adds the tag and empties the field.
  const commit = (typed: string) => { const tag = typed.trim().replace(/,/g, '').slice(0, 20); if (tag && !value.includes(tag)) onChange([...value, tag]) }
  // M2: the last chip, 「新标签」, opens the small box (✕, or a click), so the whole row walks with ← → like the chips.
  return <ToggleChips label={label} options={[...new Set([...known, ...value])].map(tag => ({ value: tag, label: tag }))} values={value} onChange={onChange} line={line}
    add={add ? { label: t('memo.tag.new.label'), field: t('memo.tag.new.label'), placeholder: t('memo.tag.new.hint'), maxLength: 20, onAdd: commit } : undefined} />
}
