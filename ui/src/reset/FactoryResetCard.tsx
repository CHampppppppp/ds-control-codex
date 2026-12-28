// AC-SAFE (design 7): 恢复出厂设置, one layer in from 设置 › 通用 › 维护. The page only asks; the App waits for the physical
// confirmation on the controller (PICK-GUARD) and does the rest. Grey with the reason while no confirmation can start.
// TASTE-519: asking is a moment in 警 over the whole window — the title, what goes, what stays, the dials while it runs,
// one action; what a physical confirmation cannot stop is the quiet line at the bottom. Closing it is as before.
import { useState } from 'react'
import { Button, Card, Hint, Inline, Moment, Notice, PhysicalConfirmPad, confirmFailureText } from '../blocks'
import { usePhysicalConfirm } from '../hooks/usePhysicalConfirm'
import { t } from '../i18n'
import type { FactoryResetState } from '../contracts/reset'
import { useFactoryReset } from './useFactoryReset'

const unavailableText: Record<NonNullable<FactoryResetState['unavailable']>, string> = {
  noController: t('confirm.unavailable.noController.status'), remoteOnly: t('confirm.unavailable.remoteOnly.status'),
  forwarding: t('confirm.unavailable.forwarding.status'), busy: t('confirm.unavailable.busy.status'),
}

/** How the last one ended, in words. `wayBack`: after a reset, the backup is how to get the old configuration back
 *  (`assets/` is gone, so 回退 is not). `check`: a refused hold's failed check, named. */
export function factoryResetOutcome(last: NonNullable<FactoryResetState['last']>): { text: string; error: boolean; wayBack?: string; check?: string } {
  switch (last.outcome) {
    case 'done': return last.backup
      ? { text: t('factoryReset.done.status', { backup: last.backup }), error: false, wayBack: t('factoryReset.wayBack.hint', { backup: last.backup }) }
      : { text: t('factoryReset.doneNoBackup.status'), error: false }
    case 'cancelled': return { text: t('factoryReset.cancelled.status'), error: false }
    case 'untrusted': return { text: t('factoryReset.untrusted.error'), error: true, check: confirmFailureText(last) ?? undefined }
    case 'unavailable': return { text: unavailableText[last.reason as keyof typeof unavailableText] ?? t('factoryReset.cancelled.status'), error: true }
    case 'failed': return { text: last.message ?? t('app.factoryReset.failed.error'), error: true }
  }
}

export function FactoryResetCard({ active, onDone }: { active: boolean; onDone?: () => void }) {
  const [open, setOpen] = useState(false)
  const { state, start } = useFactoryReset(active, onDone)
  const confirm = usePhysicalConfirm(active && open)
  const why = state?.unavailable ? unavailableText[state.unavailable] : null
  const last = state?.last ? factoryResetOutcome(state.last) : null
  const running = !!state?.running
  const close = () => { if (running) confirm.cancel(); setOpen(false) }
  // UI-0.6.1: the layer it stands in is its heading; 警 is the moment's that asks, not this button's.
  return <Card label={t('factoryReset.title')}
    foot={<Button disabled={!active || !state || !!why || running} onClick={() => setOpen(true)}>{t('factoryReset.start.action')}</Button>}>
    {why && <Notice>{t('factoryReset.unavailable.status', { why })}</Notice>}
    {!open && last && <Notice tone={last.error ? 'error' : undefined}>{last.text}</Notice>}
    {!open && last?.wayBack && <Hint>{last.wayBack}</Hint>}
    {!open && last?.check && <Hint>{last.check}</Hint>}
    {open && <Moment label={t('factoryReset.title')} tone="danger" onClose={close} title={t('factoryReset.title')}
      sentence={t('factoryReset.cleared.hint')} note={t('factoryReset.limit.hint')} initialFocus="[data-moment-cancel]">
      <Hint>{t('factoryReset.kept.hint')}</Hint>
      {(running || confirm.state?.active) && <PhysicalConfirmPad state={confirm.state} onCancel={confirm.cancel} title={t('factoryReset.confirm.prompt')} reveal />}
      {!running && last && <Notice tone={last.error ? 'error' : undefined}>{last.text}</Notice>}
      {!running && last?.wayBack && <Hint>{last.wayBack}</Hint>}
      {!running && last?.check && <Hint>{last.check}</Hint>}
      <Inline>
        <Button size="default" autoFocus data-moment-cancel="" onClick={close}>{running ? t('action.cancel.action') : t('action.close.action')}</Button>
        {!running && <Button size="default" kind="primary" disabled={!!why} onClick={() => void start()}>{t('factoryReset.confirm.action')}</Button>}
      </Inline>
    </Moment>}
  </Card>
}
