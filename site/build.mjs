// 拼出整个网页：node site/build.mjs [输出文件夹，默认 site/dist]。那个文件夹是静态的，放到哪都能开（GitHub Pages、任何静态服务）。
//   先在 ui/ 里 npm ci：三维库 three 从 ui/node_modules 拿。
//   改了字（words.js、guide.json、show/score.js）以后，先 node site/fonts.mjs，字体只带用到的字。
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
const here = dirname(fileURLToPath(import.meta.url)), root = join(here, '..'), out = resolve(process.argv[2] ?? join(here, 'dist'))
const SHOW = join(here, 'show'), THREE = join(root, 'ui/node_modules/three')
rmSync(out, { recursive: true, force: true }); mkdirSync(join(out, 'show/lab'), { recursive: true })
const read = f => readFileSync(f, 'utf8'), swap = (text, from, to, file) => { if (!text.includes(from)) throw new Error(`${file} 变了，找不到：${from}`); return text.replace(from, () => to) }

for (const f of ['index.html', 'site.css', 'site.js', 'words.js', 'fonts.css']) cpSync(join(here, f), join(out, f))
for (const f of ['fonts', 'sound']) for (const n of readdirSync(join(here, f))) cpSync(join(here, f, n), join(out, f === 'sound' ? n : join(f, n)))
writeFileSync(join(out, 'texts.js'), `export const guide = ${read(join(here, 'guide.json'))}\nexport const asks = ${read(join(root, 'docs/agent-prompts.json'))}\n`)

for (const f of readdirSync(SHOW)) if (/\.(js|css)$/.test(f)) cpSync(join(SHOW, f), join(out, 'show', f))
for (const f of ['fonts', 'pages']) cpSync(join(SHOW, f), join(out, 'show', f), { recursive: true })
for (const f of ['air.mp4', 'dice.mp4', 'hits.js']) cpSync(join(SHOW, 'lab', f), join(out, 'show/lab', f))
// 模型和轨迹收进一个脚本：有的静态服务不肯发 .glb、.bin
const bins = Object.fromEntries(['pad.glb', 'pad-lite.bin', ...readdirSync(join(SHOW, 'tide')).map(f => 'tide/' + f)].map(f => [f, readFileSync(join(SHOW, f)).toString('base64')]))
writeFileSync(join(out, 'show/bins.js'), `const BINS = ${JSON.stringify(bins, null, 1)}\nexport const bytes = f => Uint8Array.from(atob(BINS[f]), c => c.charCodeAt(0)).buffer\n`)
let pad = read(join(SHOW, 'pad.js')), tide = read(join(SHOW, 'tide.js'))
pad = `import { bytes } from './bins.js'\n` + swap(pad, 'loadAsync(modelURL)', `parseAsync(bytes('pad.glb'), '')`, 'pad.js')
tide = `import { bytes as packed } from './bins.js'\n` + swap(tide, 'fetch(url(f)).then(a => a.arrayBuffer())', 'Promise.resolve(packed(f))', 'tide.js')
writeFileSync(join(out, 'show/pad.js'), pad); writeFileSync(join(out, 'show/tide.js'), tide)

for (const [from, to] of [['build/three.module.min.js', 'three.module.min.js'], ['build/three.core.min.js', 'three.core.min.js'], ...['loaders/GLTFLoader.js', 'geometries/RoundedBoxGeometry.js', 'utils/BufferGeometryUtils.js', 'utils/SkeletonUtils.js'].map(f => ['examples/jsm/' + f, f])]) { mkdirSync(dirname(join(out, 'three', to)), { recursive: true }); cpSync(join(THREE, from), join(out, 'three', to)) }
cpSync(join(THREE, 'LICENSE'), join(out, 'three/LICENSE.txt'))
console.log('网页在', out)
