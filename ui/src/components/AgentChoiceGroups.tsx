// HARNESS · 设置 › Agent: who AIDA is, and who tidies after a recording, each with its model and reasoning effort. Tidying
// is turned on in 随手记 (it starts by itself, so the controller confirms it); here its Agent can be changed while it is on.
import { useEffect, useState } from 'react'
import type { AidaOptionsState } from '../contracts/agent'
import type { DSControlModel } from '../hooks/useDSControl'
import { usePhysicalConfirm } from '../hooks/usePhysicalConfirm'
import { Hint, Notice, OpenRow, OptionGroup, PhysicalConfirmPad } from '../blocks'
import { NativeError } from '../bridge'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { useBridge } from '../workshop/bridge'
import { openSettings } from '../settings/open'
import { AgentChoice } from './AgentChoice'

export function AidaAgentGroup() {
  const client = useBridge(), cue = usePadCue()
  const [state, setState] = useState<AidaOptionsState | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const ask = (payload: Record<string, unknown>) => client.request<{ state: AidaOptionsState }>('aidaOptions', payload)
    .then(reply => { if (Array.isArray(reply?.state?.agents)) setState(reply.state) })
  useEffect(() => { if (client.isActive) void ask({}).catch(() => undefined) }, [client]) // eslint-disable-line react-hooks/exhaustive-deps
  if (!state) return null
  const change = (payload: Record<string, unknown>) => {
    setProblem(null)
    void ask(payload).then(() => cue('activate')).catch(error => {
      setProblem(error instanceof NativeError && error.message ? error.message : t('agent.aida.failed.error')); cue('deny')
    })
  }
  const agent = state.agent ?? state.agents[0]?.id ?? '', options = state.options[agent]
  return <OptionGroup title={t('agent.aida.title')}>
    <AgentChoice key={agent} setting="agent.aida" agents={state.agents} agent={agent} model={options?.model ?? null} effort={options?.effort ?? null}
      onAgent={id => change({ agent: id })} onOptions={next => change({ ...next, forAgent: agent })} />
    {problem && <Notice tone="error">{problem}</Notice>}
  </OptionGroup>
}

export function TidyAgentGroup({ model }: { model: DSControlModel }) {
  const tidy = model.snapshot?.memo?.tidy
  const confirm = usePhysicalConfirm(!!tidy?.asking)
  if (!tidy) return null
  const agent = tidy.asking ?? tidy.agent
  return <OptionGroup title={t('memo.tidy.title')}>
    {tidy.enabled && agent
      ? <AgentChoice key={agent} setting="agent.tidy" agents={tidy.agents} agent={agent} model={tidy.model ?? null} effort={tidy.effort ?? null}
        issues={agent === tidy.agent ? { model: tidy.modelIssue, effort: tidy.effortIssue } : undefined} disabled={!!tidy.asking}
        onAgent={id => { if (id !== tidy.agent) void model.setMemoTidy(true, id) }}
        onOptions={next => void model.setMemoTidyOptions({ ...next, forAgent: agent })} />
      : <OpenRow title={t('memo.tidy.switch.label')} setting="agent.tidy.off" value={t('agent.tidy.off.status')} onOpen={() => openSettings('memo')} />}
    {tidy.asking && <PhysicalConfirmPad state={confirm.state} onCancel={confirm.cancel} title={t('memo.tidy.confirm.prompt')} reveal />}
    {tidy.enabled && !tidy.asking && <Hint>{t('agent.tidy.confirm.hint')}</Hint>}
  </OptionGroup>
}
