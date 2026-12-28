// TASTE-104: docs/ui-rules.md §长相 — styles only through the theme variables. Every stylesheet and page file goes
// through every rule, and any break fails: RULES-DEBT emptied and removed the pending list. Keep a literal on purpose
// only through `exempt` in style.ts (colours through the register in ownColors.ts), with the reason.
import { describe, expect, it } from 'vitest'
import { join } from 'node:path'
import { read, repo, withoutComments } from './scan'
import { exempt, exemptReason, lineText, styleRules, styleSources } from './style'

const sources = styleSources().map(file => { const text = read(join(repo, file)); return { file, text, code: withoutComments(text) } })

describe.each(styleRules)('ui-rules §长相: $name ($id)', rule => {
  const found = new Map(sources.filter(({ file }) => !exemptReason(rule.id, file))
    .map(({ file, text, code }) => [file, rule.lines(code, file).map(line => `${file}:${line}  ${lineText(text, line)}`)] as const)
    .filter(([, lines]) => lines.length))

  it('no file breaks it', () => {
    const fresh = [...found].flatMap(([, lines]) => lines.slice(0, 5))
    expect(fresh, `违反 docs/ui-rules.md §长相「${rule.name}」：${rule.fix}`).toEqual([])
  })
  it('every exemption still has something to keep', () => {
    const kept = Object.keys(exempt[rule.id] ?? {}).filter(path => !path.endsWith('/'))
    const clean = kept.filter(file => { const source = sources.find(entry => entry.file === file); return !source || rule.lines(source.code, file).length === 0 })
    expect(clean, `不再需要放行：从 ui/src/rules/style.ts 的 exempt.${rule.id} 里删掉`).toEqual([])
  })
})

// The patterns themselves, on small samples, so a later edit to a regex cannot quietly stop catching things.
describe('the style rules catch what they say', () => {
  const lines = (id: string, code: string, file = 'x.css') => styleRules.find(rule => rule.id === id)!.lines(code, file)
  it.each([
    ['color', '.a { color: #fff; }', 'x.css', 1],
    ['color', '.a { background: rgba(0, 0, 0, .4); }', 'x.css', 1],
    ['color', '.a { color: white; white-space: nowrap }', 'x.css', 1],
    ['color', "new Color(0x16243a)", 'x.ts', 1],
    ['color', '<div className="bg-zinc-800 text-white" />', 'x.tsx', 1],
    ['color', '.a { color: var(--ink); background: var(--slab); white-space: nowrap }', 'x.css', 0],
    ['color', '<div className="bg-paper text-ink" />', 'x.tsx', 0],
    ['font-size', '.a { font-size: 14px }', 'x.css', 1],
    ['font-size', '.a { font-size: 1.2em }', 'x.css', 1],
    ['font-size', '<p className="text-sm" />', 'x.tsx', 1],
    ['font-size', '<p style={{ fontSize: 11 }} />', 'x.tsx', 1],
    ['font-size', '.a { font-size: 17px } .b { font-size: var(--text-hint) } .c { font-size: 1em }', 'x.css', 0],
    ['font-size', '<p className="text-option text-[13px]" style={{ fontSize: 12 }} />', 'x.tsx', 0],
    ['spacing', '.a { padding: 6px 12px }', 'x.css', 1],
    ['spacing', '.a { gap: 0.625rem }', 'x.css', 1],
    ['spacing', '<div className="px-2.5" />', 'x.tsx', 1],
    ['spacing', '<div style={{ marginTop: 10 }} />', 'x.tsx', 1],
    ['spacing', '.a { padding: 8px var(--space-12); margin: 0 auto; gap: 0.5rem }', 'x.css', 0],
    ['spacing', '<div className="p-4 gap-6 -mt-2" style={{ padding: 16 }} />', 'x.tsx', 0],
    ['gradient', '.a { background: linear-gradient(red, blue) }', 'x.css', 1],
    ['gradient', 'context.createRadialGradient(0, 0, 1, 0, 0, 2)', 'x.ts', 1],
    ['rounded', '.a { border-radius: 6px }', 'x.css', 1],
    ['rounded', '.a { border-radius: var(--radius-lg) }', 'x.css', 1],
    ['rounded', '<div className="rounded-md" />', 'x.tsx', 1],
    ['rounded', '.a { border-radius: 50% } .b { border-radius: 0 }', 'x.css', 0],
    ['rounded', '<div className="rounded-full rounded-none" style={{ borderRadius: \'50%\' }} />', 'x.tsx', 0],
    ['cut', '.a { transform: skewX(-12deg) }', 'x.css', 1],
    ['cut', '.a { clip-path: polygon(8px 0, 100% 0, calc(100% - 8px) 100%, 0 100%) }', 'x.css', 1],
    ['cut', '<div className="-skew-x-12" />', 'x.tsx', 1],
    ['cut', '.a { clip-path: polygon(calc(var(--cut-tl) * 1em) 0, 100% 0, 100% 100%, 0 100%) }', 'x.css', 0],
  ])('%s: %s', (id, code, file, count) => {
    expect(lines(id, code, file).length).toBe(count)
  })
})
