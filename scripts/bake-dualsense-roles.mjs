#!/usr/bin/env node
// TASTE-303: writes ui/src/core/dualsenseRoles.json from the model's textures. Needs `npm run dev` running in ui/
// (pass its address as the first argument, default http://127.0.0.1:5173) and Google Chrome. Run again only if the model changes.
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const base = process.argv[2] ?? 'http://127.0.0.1:5173'
const chrome = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const dom = execFileSync(chrome, ['--headless=new', '--virtual-time-budget=30000', '--dump-dom', `${base}/src/preview/bake/index.html`], { encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore'] })
const text = dom.match(/<pre id="out">([\s\S]*?)<\/pre>/)?.[1] ?? ''
if (!text.startsWith('[')) throw new Error(`bake page did not finish: ${text.slice(0, 200)}`)
const meshes = JSON.parse(text.replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>'))
const model = readFileSync(join(root, 'ui/vite.config.ts'), 'utf8').match(/modelHash = '([0-9a-f]{64})'/)[1]
for (const mesh of meshes) console.log(`${mesh.name} (${mesh.material}): ${mesh.count} vertices — shell ${mesh.tally[0]}, core ${mesh.tally[1]}, light bar ${mesh.tally[2]}`)
writeFileSync(join(root, 'ui/src/core/dualsenseRoles.json'), JSON.stringify({ model, meshes: meshes.map(({ tally, ...rest }) => rest) }) + '\n')
