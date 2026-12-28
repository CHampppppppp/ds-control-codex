// GITHUB-START: a note is raised with the user's own `gh` / `glab`, and many people have
// neither it nor an account. Choosing a repository asks the app first; when something is missing, this says what GitHub is
// good for and gives a prompt their Agent does the rest with. The note itself never waits for it.
import { useRef, useState, type ReactNode } from 'react'
import { Button, Hint, Inline, Moment, useCopy } from '../blocks'
import type { IssueAccess } from '../contracts'
import { t } from '../i18n'

/**
 * `check(target)` (a repository's id, or a pasted link): whether to go on. Only a tool that is missing or signed out stops
 * it and opens `help`; when it cannot be found out, raising goes on and says itself what went wrong.
 */
export function useIssueAccess(ask: (target: string) => Promise<IssueAccess | null>): { check: (target: string) => Promise<boolean>; help: ReactNode } {
  const [missing, setMissing] = useState<IssueAccess | null>(null), asking = useRef(false)
  const check = async (target: string) => {
    if (asking.current) return false
    asking.current = true
    const found = await ask(target).catch(() => null)
    asking.current = false
    const go = found?.state !== 'missing' && found?.state !== 'signedOut'
    if (!go) setMissing(found!)
    return go
  }
  return { check, help: missing && <Connect access={missing} onClose={() => setMissing(null)} /> }
}

function Connect({ access, onClose }: { access: IssueAccess; onClose: () => void }) {
  const [copied, setCopied] = useState(false), copy = useCopy()
  const github = access.kind !== 'gitlab', name = github ? 'GitHub' : 'GitLab'
  const prompt = github ? t('github.prompt.text') : t('github.gitlab.prompt.text', { host: access.host ?? '' })
  return <Moment label={t('github.connect.title', { name })} title={t('github.connect.title', { name })} sentence={t('github.connect.text')} onClose={onClose}>
    <Hint>{github ? t('github.about.text') : t('github.gitlab.about.text', { host: access.host ?? '' })}</Hint>
    <Hint>{copied ? t('github.copied.status') : t('github.agent.text')}</Hint>
    <Inline>
      <Button kind="primary" autoFocus onClick={() => void copy(prompt).then(worked => { if (worked) setCopied(true) })}>{copied ? t('action.copied.status') : t('github.copy.action')}</Button>
      <Button onClick={onClose}>{copied ? t('action.done.action') : t('github.later.action')}</Button>
    </Inline>
  </Moment>
}
