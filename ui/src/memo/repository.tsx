// SHAPE-07 (design.md §3.17 「头上只写短名」): a repository is called by its short name; the platform and the owner, which
// tell two of the same name apart, are a dropdown's second column. An issue raised is 「仓库 #号」.
import { t } from '../i18n'

/** 「GitHub · Lunar13737/ds-control」 (the label the app gives a repository) → its name and what tells it apart. */
export function repositoryName(label: string): { name: string; note: string } {
  const at = label.indexOf(' · ')
  const [platform, path] = at < 0 ? ['', label] : [label.slice(0, at), label.slice(at + 3)]
  const cut = path.lastIndexOf('/')
  const owner = cut < 0 ? '' : path.slice(0, cut)
  return { name: path.slice(cut + 1), note: [platform, owner].filter(Boolean).join(' · ') }
}

/** A repository as a dropdown's option: the short name on its head, the platform and owner beside it in the list. */
export const repositoryOption = (id: string, label: string) => {
  const { name, note } = repositoryName(label)
  return <option key={id} value={id} label={name}>{name}{note && <small>{note}</small>}</option>
}

const issuePattern = /\/([^/]+)\/(?:-\/)?(?:issues|merge_requests|pull)\/(\d+)/
/** An issue's link → 「ds-control #128」 (GitHub's …/owner/name/issues/128, GitLab's …/group/name/-/issues/12). */
export function issueName(link: string): string {
  const found = issuePattern.exec(link)
  return found ? t('memo.issue.name', { repository: found[1], number: found[2] }) : link.replace(/^https?:\/\//, '')
}

/** A note's issues, a run per repository in their order: the repository's short name once, then each issue's number
 *  (the issue row at the smallest window: three 「仓库 #号」 marks of a 20-character name do not fit in two lines). */
export function issueRuns(links: readonly string[]): { repository: string; issues: { link: string; number: string; name: string }[] }[] {
  const runs: ReturnType<typeof issueRuns> = []
  for (const link of links) {
    const found = issuePattern.exec(link), repository = found?.[1] ?? ''
    const issue = { link, number: found ? t('memo.issue.number', { number: found[2] }) : link.replace(/^https?:\/\//, ''), name: issueName(link) }
    if (runs.at(-1)?.repository === repository) runs.at(-1)!.issues.push(issue); else runs.push({ repository, issues: [issue] })
  }
  return runs
}
