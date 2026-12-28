// AC-SAFE: in 设置 › 通用 › 诊断与日志 — the last change made in config.json from outside the App (loaded, or refused and
// why) and the configuration's warnings (things that work but are probably not meant).
import { Card, Notice } from '../blocks'
import { currentLanguage, t } from '../i18n'
import type { ConfigStatus } from '../contracts/reset'

const time = (iso: string) => { const date = new Date(iso); return Number.isNaN(date.getTime()) ? iso : date.toLocaleTimeString(currentLanguage()) }

/** TASTE-516: every line at one size (a Notice). A refused change and a history that failed to save are also in the
 *  notice center (TASTE-402), red and counted; here they are said plainly, with the details only this card has. */
export function ConfigStatusCard({ status }: { status: ConfigStatus | null }) {
  const change = status?.lastExternalChange
  return <Card title={t('configStatus.title')}>
    <div className="diagnostics-lines" aria-label={t('configStatus.external.label')}>
      {!change ? <Notice>{t('configStatus.external.none.status')}</Notice>
        : change.accepted ? <Notice>{t('configStatus.external.loaded.status', { time: time(change.at) })}</Notice>
          : <>
            <Notice>{t('configStatus.external.rejected.error', { time: time(change.at) })}</Notice>
            {change.problems.map((problem, index) => <Notice key={index}>{problem.path ? t('configStatus.problem.label', { path: problem.path, reason: problem.reason }) : problem.reason}</Notice>)}
          </>}
    </div>
    <div className="diagnostics-lines" aria-label={t('configStatus.warnings.label')}>
      {status && !status.warnings.length && <Notice>{t('configStatus.warnings.none.status')}</Notice>}
      {status?.warnings.map((warning, index) => <Notice key={index}>{t('configStatus.warning.status', { reason: warning.reason, next: warning.next })}</Notice>)}
    </div>
    {status?.historyError && <Notice>{t('configStatus.history.error', { error: status.historyError })}</Notice>}
  </Card>
}
