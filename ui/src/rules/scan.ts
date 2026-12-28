// UNIFY: reads the source tree for the rule checks (docs/ui-rules.md §检查). Test-only; nothing here ships.
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { relative, resolve } from 'node:path'

/**
 * Every path the checks see is written with `/`, whatever the system writes (XP-101). The rules, the pending lists and
 * the exemptions name files as `ui/src/...`; with the system's own separator a rule matched no file on Windows and
 * passed without having looked at anything. Node reads a `/` path on every system.
 */
export const slashed = (path: string) => path.replaceAll('\\', '/')
export const repo = slashed(resolve(__dirname, '../../..'))
export const uiSource = `${repo}/ui/src`

export function files(root: string, extensions: string[]): string[] {
  const out: string[] = []
  const walk = (directory: string) => {
    for (const name of readdirSync(directory).sort()) {
      const path = `${directory}/${name}`
      if (statSync(path).isDirectory()) walk(path)
      else if (extensions.some(extension => name.endsWith(extension))) out.push(path)
    }
  }
  walk(slashed(root))
  return out
}
export const read = (path: string) => readFileSync(path, 'utf8')
/** The path from the repository root, with `/`. */
export const named = (path: string) => slashed(relative(repo, path))

/** The page's own code: not tests, not the test helpers, not these checks. */
export const pageFiles = () => files(uiSource, ['.ts', '.tsx']).filter(path => !/\.test\.tsx?$/.test(path) && !/\/(test|rules)\//.test(path) && !path.endsWith('/workshop/testing.ts') && !path.endsWith('/pad/testLayout.ts'))
export const swiftFiles = () => files(`${repo}/Sources`, ['.swift'])

/**
 * The file with its comments blanked out (same length, same lines), so a rule sees code and text only.
 * Knows `//`, block comments, quoted strings and nested template literals; a quote left open ends at the line break.
 */
export function withoutComments(text: string): string {
  const out = text.split('')
  type State = { kind: 'code'; depth: number } | { kind: 'template' }
  const stack: State[] = [{ kind: 'code', depth: 0 }]
  let quote: string | null = null
  for (let i = 0; i < text.length; i++) {
    const c = text[i], next = text[i + 1], top = stack[stack.length - 1]
    if (quote) {
      if (c === '\\') i++
      else if (c === quote || c === '\n') quote = null
      continue
    }
    if (top.kind === 'template') {
      if (c === '\\') i++
      else if (c === '`') stack.pop()
      else if (c === '$' && next === '{') { stack.push({ kind: 'code', depth: 0 }); i++ }
      continue
    }
    // A line comment — but not `https://`, and not an escaped slash in a regex (`\/\//`).
    if (c === '/' && next === '/' && text[i - 1] !== ':' && text[i - 1] !== '\\') { while (i < text.length && text[i] !== '\n') out[i++] = ' '; continue }
    if (c === '/' && next === '*') {
      const end = text.indexOf('*/', i + 2), stop = end < 0 ? text.length : end + 2
      for (; i < stop; i++) if (text[i] !== '\n') out[i] = ' '
      i--; continue
    }
    if (c === '"' || c === "'") quote = c
    else if (c === '`') stack.push({ kind: 'template' })
    else if (c === '{') top.depth++
    else if (c === '}') { if (top.depth === 0 && stack.length > 1) stack.pop(); else top.depth-- }
  }
  return out.join('')
}

const cjk = /[㐀-鿿＀-￯　-〿]/
/** Lines (1-based) with Chinese outside comments. */
export function chineseLines(text: string): number[] {
  return withoutComments(text).split('\n').flatMap((line, index) => cjk.test(line) ? [index + 1] : [])
}

/** Every quoted literal that looks like a dictionary key (`a.b.c`), wherever it is used. */
export function keyLiterals(text: string): Set<string> {
  return new Set([...text.matchAll(/['"`]([A-Za-z][\w-]*(?:\.[\w#-]+)+)['"`]/g)].map(match => match[1]))
}
/** Families asked for by id: `t.of('light.state', id)`, `t.has(...)`, `L10n.of("light.state", id)`. */
export function keyFamilies(text: string): Set<string> {
  return new Set([...text.matchAll(/\b(?:t\.of|t\.has|L10n\.of)\(\s*['"]([\w.-]+)['"]/g)].map(match => match[1]))
}
/** Keys passed straight to `t(...)` / `L10n.t(...)`. */
export function directKeys(text: string): Set<string> {
  return new Set([...text.matchAll(/(?:\bt|L10n\.t)\(\s*['"]([\w.#-]+)['"]/g)].map(match => match[1]))
}
