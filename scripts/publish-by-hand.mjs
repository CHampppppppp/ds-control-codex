#!/usr/bin/env node
// What site.yml and the last job of package.yml do, for when GitHub Actions does not run. How to use it: docs/RELEASING.md.
//   node scripts/publish-by-hand.mjs site [--dry-run]                    the page, to the branch gh-pages
//   node scripts/publish-by-hand.mjs release <folder> [--dry-run]        the packages in the folder, as a DRAFT release
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('..', import.meta.url)), args = process.argv.slice(2), dry = args.includes('--dry-run')
const [what, folder] = args.filter(word => word !== '--dry-run')
const run = (tool, ...words) => execFileSync(tool, words, { cwd: root, stdio: ['ignore', 'pipe', 'inherit'] }).toString().trim()
const stop = text => { console.error(text); process.exit(1) }

if (run('git', 'status', '--porcelain')) stop('There are changes that are not committed. What goes out has to be a commit.')
const commit = run('git', 'rev-parse', '--short', 'HEAD')

if (what === 'site') {
  const out = mkdtempSync(join(tmpdir(), 'ds-control-site-'))
  try {
    run(process.execPath, join(root, 'site/build.mjs'), out)
    writeFileSync(join(out, '.nojekyll'), '')   // GitHub puts the files out as they are, without a build and without Actions
    const git = (...words) => execFileSync('git', ['-C', out, ...words], { stdio: ['ignore', 'pipe', 'inherit'] }).toString().trim()
    git('init', '-q', '-b', 'gh-pages'); git('add', '-A')
    // One commit and no history: the page is made from site/, and its pictures would pile up here.
    const who = ['name', 'email'].flatMap(key => ['-c', `user.${key}=${run('git', 'config', `user.${key}`)}`])
    git(...who, 'commit', '-q', '-m', `The website, from ${commit}`)
    if (dry) console.log(`Built from ${commit}: ${git('ls-files').split('\n').length} files. Nothing was pushed.`)
    else { git('push', '-q', '--force', run('git', 'remote', 'get-url', 'origin'), 'gh-pages'); console.log(`gh-pages has the page from ${commit}.`) }
  } finally { rmSync(out, { recursive: true, force: true }) }
} else if (what === 'release' && folder && existsSync(folder)) {
  const version = readFileSync(join(root, 'VERSION'), 'utf8').trim(), tag = `v${version}`, from = resolve(folder)
  const packages = readdirSync(from).filter(file => /\.(dmg|exe)$/.test(file))
  for (const [system, end] of [['macOS', '.dmg'], ['Windows', '-windows-x64.exe']])
    if (!packages.some(file => file.includes(version) && file.endsWith(end))) stop(`No ${system} package of ${version} in ${from}.`)
  const other = packages.filter(file => !file.includes(version))
  if (other.length) stop(`Of another version: ${other.join(', ')}`)
  if (!run('git', 'tag', '--points-at', 'HEAD').split('\n').includes(tag)) stop(`HEAD is not ${tag}. Tag the commit the packages were made from, and check it out.`)
  const sums = packages.map(file => `${createHash('sha256').update(readFileSync(join(from, file))).digest('hex')}  ${file}\n`).join('')
  writeFileSync(join(from, 'SHA256SUMS.txt'), sums); process.stdout.write(sums)
  const notes = join(root, `docs/releases/wireless-${version}.md`)
  const words = ['release', 'create', tag, ...[...packages, 'SHA256SUMS.txt'].map(file => join(from, file)), '--draft', '--verify-tag',
    '--title', `DS Control ${version}`, ...existsSync(notes) ? ['--notes-file', notes] : ['--generate-notes']]
  console.log(dry ? `gh ${words.join(' ')}\nNothing was uploaded.` : run('gh', ...words))
} else stop('site, or release <folder with the .dmg and the .exe>')
