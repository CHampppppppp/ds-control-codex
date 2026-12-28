// AC-COVER B10: 录完自动整理 in the notes tab's settings. Turning on and choosing another Agent only ask; the App waits
// for the physical confirmation on the controller (PICK-GUARD). Off is at once. Agents that cannot tidy here are grey,
// with the reason; unsupported models or reasoning effort levels are surfaced explicitly with no silent fallback.
import { useState } from 'react'
import type { MemoTidy, MemoTidyNote } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { usePhysicalConfirm } from '../hooks/usePhysicalConfirm'
import { Button, Card, Hint, Inline, Notice, PhysicalConfirmPad, Row, Rows, Switch, TextArea, confirmFailureText } from '../blocks'
import { t } from '../i18n'
import { AgentChoice, confirmUnavailable, tidyAgentName, tidyReason } from './AgentChoice'

export { tidyAgentName, tidyReason }

/** The reason inside a sentence, in brackets: without its own full stop. */
export const tidyReasonInline = (reason: string | null | undefined): string => tidyReason(reason).replace(/[.\u3002]$/, '')
/** A note's mark in the list. */
export function tidyMark(note: MemoTidyNote): string {
  switch (note.state) {
    case 'tidied': return t('memo.tidy.mark.tidied.status')
    case 'waiting': return t('memo.tidy.mark.waiting.status')
    case 'running': return t('memo.tidy.mark.running.status')
    case 'failed': return t('memo.tidy.mark.failed.status', { reason: tidyReason(note.reason) })
  }
}

/** How the last request ended, once this page asked; null while nothing is to be said. A refused hold names its check
 *  in `hint`. */
function outcome(tidy: MemoTidy, since: number | null): { text: string; error: boolean; hint?: string } | null {
  const last = tidy.last
  if (!last || since === null || last.at < since || tidy.asking) return null
  switch (last.outcome) {
    case 'confirmed': return tidy.effective ? { text: t('memo.tidy.on.status', { agent: tidyAgentName(last.agent) }), error: false } : null
    case 'cancelled': return { text: t('memo.tidy.cancelled.status'), error: false }
    case 'untrusted': return { text: t('memo.tidy.untrusted.error'), error: true, hint: confirmFailureText(last) ?? undefined }
    case 'unavailable': return { text: t('memo.tidy.unavailable.error', { why: tidyReason(last.reason) }), error: true }
    default: return { text: t('memo.tidy.cancelled.status'), error: false }
  }
}

export function MemoTidySettings({ model }: { model: DSControlModel }) {
  const tidy = model.snapshot?.memo?.tidy
  const [picked, setPicked] = useState<string | null>(null)
  const [since, setSince] = useState<number | null>(null)
  const confirm = usePhysicalConfirm(!!tidy?.asking)
  if (!tidy) return null
  const usable = tidy.agents.filter(agent => agent.available)
  // While on, the picker shows the Agent in effect (or the one being confirmed): a cancelled switch goes back.
  const fallback = usable[0]?.id ?? tidy.agents[0]?.id ?? ''
  const agent = tidy.asking ?? (tidy.enabled ? tidy.agent ?? picked ?? fallback : picked ?? tidy.agent ?? fallback)
  const chosen = tidy.agents.find(item => item.id === agent)
  const why = tidy.unavailable ? confirmUnavailable(tidy.unavailable) : null
  const asking = !!tidy.asking
  const ask = async (id: string) => { setSince(Date.now() - 1000); await model.setMemoTidy(true, id) }
  const turn = (on: boolean) => { if (on) void ask(agent); else { setPicked(null); void model.setMemoTidy(false) } }
  const choose = (id: string) => { setPicked(id); if (tidy.enabled && id !== tidy.agent) void ask(id) }

  const failedNotes = Object.values(tidy.notes ?? {}).filter(note => note?.state === 'failed')
  const failed = failedNotes.length
  // The Agents that could not sign in, each with the command that signs it in (or its own app).
  const signIn = [...new Set(failedNotes.filter(note => note?.reason === 'signIn').map(note => note?.agent))]
    .flatMap(id => tidy.agents.filter(item => item.id === id))
  const effortFailed = failedNotes.some(note => note?.reason === 'effort' || note?.reason === 'unsupportedEffort')
  const lastDetail = failedNotes.find(note => note?.detail)?.detail ?? null
  const said = outcome(tidy, since)
  return <Card title={t('memo.tidy.title')}>
    <Rows>
      <Row title={t('memo.tidy.switch.label')}>
        <Switch label={t('memo.tidy.title')} checked={tidy.enabled} disabled={asking || (!tidy.enabled && (!!why || !chosen?.available))} onChange={turn} />
      </Row>
    </Rows>
    <AgentChoice agents={tidy.agents} agent={agent} model={tidy.model ?? null} effort={tidy.effort ?? null}
      issues={agent === tidy.agent ? { model: tidy.modelIssue, effort: tidy.effortIssue } : undefined} disabled={asking}
      onAgent={choose} onOptions={next => void model.setMemoTidyOptions({ ...next, forAgent: agent })} />
    <Rows>
      <Row title={t('memo.tidy.instructions.label')}>
        <TextArea label={t('memo.tidy.instructions.label')} value={tidy.instructions} rows={3} placeholder={t('memo.tidy.instructions.placeholder')}
          onCommit={text => { if (text.trim() !== tidy.instructions) void model.setMemoTidyInstructions(text) }} />
      </Row>
    </Rows>
    {/* Under the controls just used, and scrolled to: the sticks are the confirmation's while it waits. */}
    {asking && <PhysicalConfirmPad state={confirm.state} onCancel={confirm.cancel} title={t('memo.tidy.confirm.prompt')} reveal />}
    {said && <Notice tone={said.error ? 'error' : undefined}>{said.text}</Notice>}
    {said?.hint && <Hint>{said.hint}</Hint>}
    <Hint>{t('memo.tidy.privacy.hint')}</Hint>
    <Hint>{t('memo.tidy.limits.hint')}</Hint>
    {why && !asking && <Notice>{t('memo.tidy.noConfirm.status', { why })}</Notice>}
    {tidy.unconfirmed && !asking && <>
      <Notice>{t('memo.tidy.unconfirmed.status', { agent: tidyAgentName(tidy.agent ?? agent) })}</Notice>
      <Inline><Button kind="primary" disabled={!!why} onClick={() => void ask(tidy.agent ?? agent)}>{t('memo.tidy.confirmNow.action')}</Button></Inline>
    </>}
    {failed > 0 && <>
      <Notice tone="error">{t('memo.tidy.failed.status', { count: failed })}</Notice>
      {lastDetail && <Hint>{t('cli.memo.tidy.detail.status', { line: lastDetail })}</Hint>}
      {signIn.map(item => <Hint key={item.id}>{item.signIn ? t('cli.memo.tidy.signIn.hint', { agent: tidyAgentName(item.id), command: item.signIn })
        : t('cli.memo.tidy.signInApp.hint', { agent: tidyAgentName(item.id) })}</Hint>)}
      {effortFailed && <Hint>{t('memo.tidy.effortFailed.hint')}</Hint>}
      <Inline><Button disabled={!tidy.effective} onClick={() => void model.retryMemoTidy()}>{t('memo.tidy.retry.action')}</Button></Inline>
    </>}
  </Card>
}
