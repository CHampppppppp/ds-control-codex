// SHAPE-07: repositories by their short names, issues as 「仓库 #号」.
import { describe, expect, it } from 'vitest'
import { issueName, issueRuns, repositoryName } from './repository'

describe('repository names (SHAPE-07)', () => {
  it('splits the app\'s label into the short name and what tells it apart', () => {
    expect(repositoryName('GitHub · Lunar13737/ds-control-voicecoil')).toEqual({ name: 'ds-control-voicecoil', note: 'GitHub · Lunar13737' })
    expect(repositoryName('GitLab · team/tools/notes')).toEqual({ name: 'notes', note: 'GitLab · team/tools' })
    expect(repositoryName('ds-control')).toEqual({ name: 'ds-control', note: '' })
  })
  it('calls an issue 「仓库 #号」 and groups a note\'s issues by repository', () => {
    expect(issueName('https://github.com/a/ds-control/issues/128')).toBe('ds-control #128')
    expect(issueName('https://gitlab.example.com/g/sub/notes/-/issues/7')).toBe('notes #7')
    expect(issueName('https://example.com/elsewhere')).toBe('example.com/elsewhere')
    expect(issueRuns(['https://github.com/a/x/issues/1', 'https://github.com/a/x/issues/2', 'https://github.com/a/y/issues/3'])
      .map(run => [run.repository, run.issues.map(issue => issue.number)])).toEqual([['x', ['#1', '#2']], ['y', ['#3']]])
  })
})
