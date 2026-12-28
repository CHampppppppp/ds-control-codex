// HARNESS: which Agent, model and reasoning effort — the same three rows for tidying after recording (随手记, 设置 › Agent)
// and for AIDA (设置 › Agent). Agents that cannot run here are grey, with the reason; a model or level the Agent does not
// take is said, with a way back, never dropped without a word.
import { useState } from 'react'
import type { MemoTidyAgent, MemoTidyModel } from '../contracts'
import { Button, Hint, Inline, Notice, Row, Rows, Select, TextField } from '../blocks'
import { t } from '../i18n'

const CUSTOM_MODEL = '__custom__'
const ALL_EFFORTS = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'] as const
const CLAUDE_ALIASES = new Set(['haiku', 'sonnet', 'fable', 'opus'])
/** How other makers' models begin, for each Agent (as `CLIMemoTidy.modelIssue`). */
const FOREIGN: Record<string, string[]> = {
  claude: ['gpt-', 'o1', 'o3', 'o4', 'codex-'],
  codex: ['claude-'],
  zcode: ['gpt-', 'o1', 'o3', 'o4', 'codex-', 'claude-', 'deepseek-'],
  deepseek: ['gpt-', 'o1', 'o3', 'o4', 'codex-', 'claude-', 'glm-'],
}

const unavailableText: Record<string, string> = {
  noController: t('confirm.unavailable.noController.status'), remoteOnly: t('confirm.unavailable.remoteOnly.status'),
  forwarding: t('confirm.unavailable.forwarding.status'), busy: t('confirm.unavailable.busy.status'),
}
/** Why the controller cannot confirm now, in words. */
export const confirmUnavailable = (reason: string) => unavailableText[reason] ?? reason

export const tidyAgentName = (id: string) => t.has('cli.memo.tidy.agent', `${id}.name`) ? t.of('cli.memo.tidy.agent', `${id}.name`) : id
export const tidyModelLabel = (id: string) => t.has('memo.tidy.modelPreset', `${id}.name`) ? t.of('memo.tidy.modelPreset', `${id}.name`) : id
export const tidyEffortLabel = (level: string) => t.has('memo.tidy.effortLevel', `${level}.name`) ? t.of('memo.tidy.effortLevel', `${level}.name`) : level

/** Why an Agent cannot tidy, or why a note was not tidied (`timeout`, `exit 3`, `effort`, `unsupportedModel` …), in the words `dsctl` uses. */
export function tidyReason(reason: string | null | undefined): string {
  if (!reason) return ''
  const exit = /^exit (-?\d+)$/.exec(reason)
  if (exit) return t('cli.memo.tidy.reason.exit.status', { code: exit[1] })
  if (unavailableText[reason]) return unavailableText[reason]
  // TASTE-905 / R3-16: the page and dsctl both say Agent (design.md 译名表).
  if (t.has('memo.tidy.reason', `${reason}.status`)) return t.of('memo.tidy.reason', `${reason}.status`)
  return t.has('cli.memo.tidy.reason', `${reason}.status`) ? t.of('cli.memo.tidy.reason', `${reason}.status`) : reason
}

function modelIssueOf(agent: string, model: string): boolean {
  const lower = model.toLowerCase()
  if (!lower) return false
  return lower === 'luna' || (agent !== 'claude' && CLAUDE_ALIASES.has(lower)) || (FOREIGN[agent] ?? []).some(prefix => lower.startsWith(prefix))
}

function effortsFor(model: string, models: MemoTidyModel[], efforts: string[]): string[] {
  const own = models.find(item => item.id.toLowerCase() === model.toLowerCase())?.efforts
  return own?.length ? own : efforts.length ? efforts : [...ALL_EFFORTS]
}

export function AgentChoice({ agents, agent, model, effort, issues, disabled, setting, onAgent, onOptions }: {
  agents: MemoTidyAgent[]; agent: string; model: string | null; effort: string | null
  /** What the App itself found wrong with them. */
  issues?: { model?: string | null; effort?: string | null }
  disabled?: boolean
  /** The rows' `data-setting` (`<setting>.agent`, `.model`, `.effort`): the settings page's context panel reads it. */
  setting?: string
  onAgent: (id: string) => void; onOptions: (next: { model?: string | null; effort?: string | null }) => void
}) {
  const [customOpen, setCustomOpen] = useState(false)
  const chosen = agents.find(item => item.id === agent)
  const models = chosen?.models ?? [], known = new Set(models.map(item => item.id))
  const savedModel = model ?? '', savedEffort = effort ?? ''
  const wrongModel = savedModel !== '' && (!!issues?.model || modelIssueOf(agent, savedModel))
  const allowed = effortsFor(savedModel, models, chosen?.efforts ?? [])
  const wrongEffort = savedEffort !== '' && (!!issues?.effort || !allowed.includes(savedEffort))
  const custom = customOpen || (savedModel !== '' && !known.has(savedModel) && !wrongModel)
  const at = (name: string) => setting && `${setting}.${name}`
  const setModel = (next: string | null) => { if (next !== model) onOptions({ model: next }) }

  return <>
    <Rows>
      <Row title={t('memo.tidy.agent.label')} setting={at('agent')} hint={chosen && !chosen.available ? tidyReason(chosen.reason) : undefined}>
        <Select label={t('memo.tidy.agent.label')} value={agent} disabled={disabled} onValueChange={id => { setCustomOpen(false); onAgent(id) }}>
          {agents.map(item => <option key={item.id} value={item.id} disabled={!item.available}>
            {item.available ? tidyAgentName(item.id) : t('memo.tidy.option.unavailable.label', { name: tidyAgentName(item.id), why: tidyReason(item.reason) })}
          </option>)}
        </Select>
      </Row>
      <Row title={t('memo.tidy.model.label')} setting={at('model')}>
        <Select label={t('memo.tidy.model.label')} value={custom ? CUSTOM_MODEL : savedModel} disabled={disabled}
          onValueChange={next => { setCustomOpen(next === CUSTOM_MODEL); if (next !== CUSTOM_MODEL) setModel(next || null) }}>
          <option value="">{t('memo.tidy.model.default.label')}</option>
          {models.map(item => <option key={item.id} value={item.id}>{tidyModelLabel(item.id)}</option>)}
          {wrongModel && !known.has(savedModel) && <option value={savedModel} disabled>
            {t('memo.tidy.option.unavailable.label', { name: savedModel, why: tidyReason('unsupportedModel') })}
          </option>}
          <option value={CUSTOM_MODEL}>{t('memo.tidy.model.custom.label')}</option>
        </Select>
      </Row>
      {custom && <Row title={t('memo.tidy.customModel.label')} setting={at('model')}>
        <TextField label={t('memo.tidy.customModel.label')} value={savedModel} maxLength={120} spellCheck={false} autoComplete="off"
          placeholder={t('memo.tidy.customModel.placeholder')} disabled={disabled}
          onCommit={text => { const next = text.trim() || null; if (next === null) setCustomOpen(false); setModel(next) }} />
      </Row>}
      <Row title={t('memo.tidy.effort.label')} setting={at('effort')}>
        <Select label={t('memo.tidy.effort.label')} value={savedEffort} disabled={disabled}
          onValueChange={next => { if ((next || null) !== effort) onOptions({ effort: next || null }) }}>
          <option value="">{t('memo.tidy.effort.default.label')}</option>
          {/* 「关」 only where thinking can be turned off. */}
          {ALL_EFFORTS.filter(level => level !== 'off' || allowed.includes(level) || savedEffort === level).map(level => {
            const supported = allowed.includes(level)
            return <option key={level} value={level} disabled={!supported}>
              {supported ? tidyEffortLabel(level) : t('memo.tidy.option.unavailable.label', { name: tidyEffortLabel(level), why: tidyReason('unsupportedEffort') })}
            </option>
          })}
        </Select>
      </Row>
    </Rows>
    {wrongModel && <>
      <Notice tone="error">{t('memo.tidy.unsupportedModel.status', { agent: tidyAgentName(agent), model: savedModel })}</Notice>
      <Inline><Button onClick={() => { setCustomOpen(false); onOptions({ model: null }) }}>{t('memo.tidy.resetModel.action')}</Button></Inline>
    </>}
    {wrongEffort && <>
      <Notice tone="error">{t('memo.tidy.unsupportedEffort.status', { target: savedModel || tidyAgentName(agent), effort: tidyEffortLabel(savedEffort) })}</Notice>
      <Inline><Button onClick={() => onOptions({ effort: null })}>{t('memo.tidy.resetEffort.action')}</Button></Inline>
    </>}
    {chosen?.modelsWarning && <Hint>{t('memo.tidy.modelsFallback.hint', { agent: tidyAgentName(agent), reason: chosen.modelsWarning })}</Hint>}
  </>
}
