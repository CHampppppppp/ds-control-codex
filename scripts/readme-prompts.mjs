#!/usr/bin/env node
// Both READMEs show the prompts of docs/agent-prompts.json, word for word: `<!-- prompt talk -->` and the block after it.
// Long lines are broken where a sentence ends, because GitHub does not wrap a code block.
//
//   node scripts/readme-prompts.mjs            write the blocks again
//   node scripts/readme-prompts.mjs --check    exit status 1 when they differ, a picture is missing or the two READMEs
//                                              do not have the same sections (CI)
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..'), check = process.argv.includes('--check'), wrong = []
const { prompts } = JSON.parse(readFileSync(join(root, 'docs/agent-prompts.json'), 'utf8'))
const wide = text => [...text].reduce((sum, c) => sum + (c > '\u2e80' ? 2 : 1), 0)
const broken = line => line.split(/(?<=[。？！；])|(?<=(?<!^\d)[.?!;:] )|(?<=[，：])|(?=https:)/).reduce((rows, part) => {
  const last = rows.at(-1)
  if (last !== undefined && wide(last + part) <= 84) rows[rows.length - 1] = last + part
  else rows.push(part)
  return rows
}, []).map(row => row.trimEnd()).join('\n')
const shape = {}
for (const [file, lang] of [['README.md', 'en'], ['README.zh-Hans.md', 'zh']]) {
  const text = readFileSync(join(root, file), 'utf8')
  const next = text.replace(/<!-- prompt (\S+) -->\n(?:```text\n(?:[\s\S]*?\n)??```\n)?/g, (_, id) => {
    const prompt = prompts.find(p => p.id === id)
    if (!prompt) { wrong.push(`${file}: docs/agent-prompts.json has no "${id}"`); return _ }
    return `<!-- prompt ${id} -->\n\`\`\`text\n${prompt.text[lang].split('\n').map(broken).join('\n')}\n\`\`\`\n`
  })
  if (next !== text) { if (check) wrong.push(`${file}: a prompt is not the one in docs/agent-prompts.json. Run node scripts/readme-prompts.mjs`); else writeFileSync(join(root, file), next) }
  for (const [, path] of next.matchAll(/(?:src|srcset)="(docs\/[^"]+)"/g)) if (!existsSync(join(root, path))) wrong.push(`${file}: no ${path}`)
  for (const [, path] of next.matchAll(/\]\((?!https?:|#|mailto:)([^)#]+)/g)) if (!existsSync(join(root, path))) wrong.push(`${file}: no ${path}`)
  shape[lang] = [...next.replace(/```[\s\S]*?```/g, '').matchAll(/^(#+) |<(details)>|<!-- (prompt \S+) -->/gm)].map(m => m[1] ?? m[2] ?? m[3]).join('\n')
}
if (shape.en !== shape.zh) wrong.push('README.md and README.zh-Hans.md do not have the same sections')
for (const line of wrong) console.error(line)
if (!wrong.length) console.log('The READMEs match.')
process.exit(wrong.length ? 1 : 0)
