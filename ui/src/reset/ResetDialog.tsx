// AC-SAFE: 恢复默认… — the user picks which blocks go back to how DS Control ships; everything else stays. Profiles, the
// user's own macros and what the skill wheels hold are never ticked unless the user ticks them.
// TASTE-519: a moment in 警 over the whole window — the title, one sentence, the blocks to tick, 恢复; what stays is the
// quiet line at the bottom. Esc / ○ or 取消 closes it, as before; the focus starts on 取消.
import { useState } from 'react'
import { Button, Hint, Inline, Moment, ToggleChips } from '../blocks'
import { t } from '../i18n'
import { resetBlocks, resetBlocksOffByDefault, type ResetBlock } from '../contracts/reset'
import { defaultResetBlocks } from './blocks'

export const resetBlockName = (block: ResetBlock) => t.of('reset.block', `${block}.name`)

export function ResetDialog({ initial = defaultResetBlocks, dirty, onClose, onReset }: {
  initial?: readonly ResetBlock[]
  /** The draft has changes that are not applied: they go too. */
  dirty?: boolean
  onClose: () => void
  onReset: (blocks: ResetBlock[]) => void
}) {
  const [chosen, setChosen] = useState<ResetBlock[]>([...initial])
  const kept = resetBlocks.filter(block => !chosen.includes(block))
  return <Moment label={t('reset.title')} tone="danger" onClose={onClose} title={t('reset.title')} sentence={t('reset.hint')}
    note={kept.length > 0 ? t('reset.kept.hint', { blocks: kept.map(resetBlockName).join(t('list.separator.label')) }) : undefined}
    initialFocus="[data-moment-cancel]">
    <ToggleChips label={t('reset.blocks.label')} options={resetBlocks.map(block => ({ value: block, label: resetBlockName(block) }))}
      values={chosen} onChange={next => setChosen(resetBlocks.filter(block => next.includes(block)))} />
    {resetBlocksOffByDefault.some(block => chosen.includes(block)) && <Hint tone="warning">{t('reset.ownWork.hint')}</Hint>}
    {dirty && <Hint tone="warning">{t('reset.dirty.hint')}</Hint>}
    <Inline>
      <Button size="default" autoFocus data-moment-cancel="" onClick={onClose}>{t('action.cancel.action')}</Button>
      <Button size="default" kind="primary" disabled={!chosen.length} onClick={() => onReset(chosen)}>{t('reset.apply.action')}</Button>
    </Inline>
  </Moment>
}
