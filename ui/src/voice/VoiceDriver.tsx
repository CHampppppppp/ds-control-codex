// XP-310 (maintainer 2026-12-23): the driver Doubao needs on Windows before the controller can press its voice key
// (Sources/DSRuntime/VoiceDriver.swift). It comes with the app and is installed only when the person presses the button here.
// The first-run guide asks the same `voiceDriver`.
import { useCallback, useEffect, useRef, useState } from 'react'
import { Button, Inline, Notice, Row, Rows, Steps } from '../blocks'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { useBridge } from '../workshop/bridge'

export interface VoiceDriverStatus {
  state: 'notNeeded' | 'missing' | 'installing' | 'restart' | 'connecting' | 'failed' | 'ready'
  /** How the last install ended, when not well: the administrator question was refused, or it failed. */
  result: 'declined' | 'failed' | null
  /** The keys a hold and a double press send now, as `dsctl set dictation-hold-key` writes them. */
  holdKey: string; toggleKey: string
}
/** How often it is asked for while something is under way. */
export const pollMilliseconds = 2000

/** `null` until it is known. `ask('install')` answers at once with `installing`; the status follows by itself. */
export function useVoiceDriver() {
  const client = useBridge()
  const [status, setStatus] = useState<VoiceDriverStatus | null>(null)
  const ask = useCallback(async (action: 'status' | 'install' | 'restart') => {
    const next = await client.request<VoiceDriverStatus>('voiceDriver', { action })
    if (next?.state) setStatus(next)   // an app without it answers something else
    return next
  }, [client])
  useEffect(() => { if (client.isActive) void ask('status').catch(() => undefined) }, [client, ask])
  const busy = status?.state === 'installing' || status?.state === 'connecting'
  useEffect(() => {
    if (!busy) return
    const timer = setInterval(() => { void ask('status').catch(() => undefined) }, pollMilliseconds)
    return () => clearInterval(timer)
  }, [busy, ask])
  return { status, ask }
}
export const voiceDriverState = (status: VoiceDriverStatus) => t.of('voiceDriver.state', `${status.state}.status`)

/** What is one layer in: the state, what will happen, and the one button for it. */
export function VoiceDriverPanel({ status, ask }: { status: VoiceDriverStatus; ask: ReturnType<typeof useVoiceDriver>['ask'] }) {
  const cue = usePadCue()
  const [problem, setProblem] = useState<string | null>(null)
  const before = useRef(status.state)
  useEffect(() => {
    if (before.current === 'installing' && status.state !== 'installing') cue(status.result ? 'deny' : 'activate')
    before.current = status.state
  }, [status, cue])
  const press = async (action: 'install' | 'restart') => {
    setProblem(null)
    try { await ask(action); cue('open') } catch (error) { setProblem(error instanceof Error ? error.message : String(error)); cue('deny') }
  }
  const { state, result } = status
  const wrong = problem ?? (state === 'failed' ? t('voiceDriver.notConnected.error') : state === 'missing' && result ? t.of('voiceDriver.result', `${result}.error`) : null)
  return <>
    <Rows><Row title={t('voiceDriver.state.label')}><span role="status">{voiceDriverState(status)}</span></Row></Rows>
    {(state === 'missing' || state === 'installing') && <Steps title={t('voiceDriver.steps.title')} items={[t('voiceDriver.step.admin.status'), t('voiceDriver.step.restart.status')]} />}
    {state === 'missing' && <Notice>{t('voiceDriver.source.hint')}</Notice>}
    {state === 'restart' && <Notice>{t('voiceDriver.save.hint')}</Notice>}
    {wrong && <Notice tone="error">{wrong}</Notice>}
    {(state === 'missing' || state === 'installing') && <Inline><Button kind="primary" size="default" disabled={state === 'installing'} onClick={() => void press('install')}>{t('voiceDriver.install.action')}</Button></Inline>}
    {state === 'restart' && <Inline><Button kind="primary" size="default" onClick={() => void press('restart')}>{t('voiceDriver.restart.action')}</Button></Inline>}
  </>
}
