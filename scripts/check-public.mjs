#!/usr/bin/env node
// What must never be in the public repository: internal work documents, someone's home folder, keys. CI runs it on every
// change. A line that is an example on purpose uses one of the names in `examples`.
//
//   node scripts/check-public.mjs        exit status 1 when anything is found
import { spawnSync } from 'node:child_process'
import { readFileSync, statSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const internal = /^docs\/(uniwork|sac|backlog|superpowers)\//
const examples = 'x|a|b|me|you|someone|somebody|name|user|username|test|tester|example|dsctl\\.exe|你的用户名|Shared|Public'
const patterns = [
  ['a home folder', new RegExp(String.raw`(?:/Users/|/home/|[A-Za-z]:\\{1,2}Users\\{1,2})(?!(?:${examples})(?![\w.-]))[\p{L}\p{N}][\p{L}\p{N}_.-]*`, 'u')],
  ['a key', /\b(?:sk-(?:ant-|proj-)?[A-Za-z0-9_-]{24,}|gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,}|glpat-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|xox[abprs]-[0-9A-Za-z-]{20,})|-----BEGIN [A-Z ]*PRIVATE KEY-----/],
]

const listed = spawnSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8', maxBuffer: 1 << 28 })
if (listed.status !== 0) throw new Error(listed.stderr)
const found = []
for (const file of listed.stdout.split('\0').filter(Boolean)) {
  if (internal.test(file)) { found.push(`${file}  an internal work document`); continue }
  const path = join(root, file)
  if (!statSync(path, { throwIfNoEntry: false })?.isFile()) continue
  const bytes = readFileSync(path)
  if (bytes.subarray(0, 8000).includes(0)) continue
  bytes.toString('utf8').split('\n').forEach((line, index) => {
    for (const [what, pattern] of patterns) {
      const match = line.match(pattern)
      // The key itself is not printed: the log is public too.
      if (match) found.push(`${file}:${index + 1}  ${what}${what === 'a key' ? '' : `: ${match[0]}`}`)
    }
  })
}
for (const line of found.slice(0, 100)) console.error(line)
if (found.length > 100) console.error(`… and ${found.length - 100} more`)
console.log(found.length ? `${found.length} found that must not be public.` : 'Nothing private found.')
process.exit(found.length ? 1 : 0)
