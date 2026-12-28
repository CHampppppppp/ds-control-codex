import { useEffect, useState } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { Button, Card, Moment, Notice, Switch } from '../blocks'
import { t } from '../i18n'
import './diagnostics.css'
import { ConfigStatusCard } from '../reset/ConfigStatusCard'
import { useConfigStatus } from '../reset/useConfigStatus'
const connection = { connected: t('diagnostics.connection.connected.status'), notDetected: t('diagnostics.connection.missing.status'), ambiguous: t('diagnostics.connection.ambiguous.status'), failed: t('diagnostics.connection.failed.status'), handedBack: t('diagnostics.connection.handedBack.status') }
/// Results of the last operation, shown above every tab so an apply is never silent. TASTE-402: only what went right;
/// what went wrong is in the notice center (notices/), counted on the top-right corner.
export function OperationMessages({ model }: { model: DSControlModel }) {
  return <div className="operation-messages" aria-label={t('diagnostics.result.label')}>
    {model.notice && <p role="status">{model.notice}</p>}
  </div>
}

/** UI-0.6.1: one layer in from 设置 › 通用 › 维护, so its cards are one column: the diagnostics, the configuration's state, the
 *  key log. */
export function DiagnosticsView({ model }: { model: DSControlModel }) {
  const result = model.refreshResult
  const status = useConfigStatus(!!model.active)
  return <>
    <Card label={t('diagnostics.title')} hint={t('diagnostics.copy.hint')}
      foot={<><Button kind="primary" onClick={() => void model.copyDiagnostics()}>{t('diagnostics.copy.action')}</Button>
        <Button onClick={() => void model.openLogs()}>{t('diagnostics.logs.action')}</Button></>}>
      {/* TASTE-516: every line of the result at one size (a Notice); a failure is also listed in the notice center above,
          so it is said here once, plainly, not in red a second time. */}
      {result && <div className="diagnostics-lines" aria-label={t('diagnostics.refresh.label')}>
        <Notice>{t('diagnostics.connection.status', { state: connection[result.connection.outcome], hidCount: result.connection.hidCount })}</Notice>
        <Notice>{result.configuration.error
          ? t(result.configuration.outcome === 'reloaded' ? 'diagnostics.config.reloadedError.status' : 'diagnostics.config.keptError.status', { message: result.configuration.error.message })
          : t(result.configuration.outcome === 'reloaded' ? 'diagnostics.config.reloaded.status' : 'diagnostics.config.kept.status')}</Notice>
        {result.connection.error && <Notice>{t('diagnostics.connection.error', { message: result.connection.error.message })}</Notice>}
        {[...new Set(result.configuration.error?.fields.map(field => field.message))].map(message => <Notice key={message}>{message}</Notice>)}
        {result.cleanupPending && <Notice>{t('diagnostics.releasing.status')}</Notice>}
        <Notice>{t('diagnostics.refresh.at.status', { time: result.finishedAt })}</Notice></div>}
    </Card>
    <ConfigStatusCard status={status} />
    <KeyLog model={model} />
  </>
}

/** Design 15: what the controller just did and what each press was decided to be, refreshed while shown. Off by default. */
function KeyLog({ model }: { model: DSControlModel }) {
  const [{ lines, enabled }, setLog] = useState({ lines: [] as string[], enabled: false })
  const [tick, setTick] = useState(0)
  const { readKeyLog } = model
  useEffect(() => {
    let live = true
    const read = () => void readKeyLog().then(next => { if (live) setLog(next) })
    read(); const timer = setInterval(read, 1000)
    return () => { live = false; clearInterval(timer) }
  }, [readKeyLog, tick])
  return <Card title={t('diagnostics.keys.title')} hint={t('diagnostics.keys.hint')}
    actions={<Switch label={t('diagnostics.keys.record.label')} checked={enabled} onChange={next => void model.setKeyLog(next).then(() => setTick(value => value + 1))} />}>
    {enabled && (lines.length ? <ol className="key-log-lines">{[...lines].reverse().map((line, index) => <li key={lines.length - index}>{line}</li>)}</ol> : <Moment compact label={t('diagnostics.keys.empty.title')} title={t('diagnostics.keys.empty.title')} sentence={t('diagnostics.keys.empty.status')} />)}   {/* TASTE-521 */}
  </Card>
}
