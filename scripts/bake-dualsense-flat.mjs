#!/usr/bin/env node
// TASTE-304: writes ui/src/core/dualsenseFlat.png, the keys scene's flat first frame (which body colour each pixel is).
// Needs the dev server running in ui/ (pass its address as the first argument, default http://127.0.0.1:5173) and
// Google Chrome. Run again only if the model, the camera or the body shader changes.
import { execFileSync } from 'node:child_process'
import { writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const base = process.argv[2] ?? 'http://127.0.0.1:5173'
const chrome = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const dom = execFileSync(chrome, ['--headless=new', '--use-angle=metal', '--virtual-time-budget=30000', '--dump-dom', `${base}/src/preview/bake/flat.html`], { encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore'] })
const text = dom.match(/<pre id="out">([\s\S]*?)<\/pre>/)?.[1] ?? ''
const data = text.match(/^data:image\/png;base64,([A-Za-z0-9+/=]+)$/)?.[1]
if (!data) throw new Error(`bake page did not finish: ${text.slice(0, 200)}`)
const file = join(root, 'ui/src/core/dualsenseFlat.png')
writeFileSync(file, Buffer.from(data, 'base64'))
console.log(`wrote ${file} (${Buffer.from(data, 'base64').length} bytes)`)
