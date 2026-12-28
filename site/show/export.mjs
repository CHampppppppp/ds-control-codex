#!/usr/bin/env node
// 宣传片：把一个页面逐帧截下来，合成视频。不加依赖：本机的无头 Chrome + ffmpeg（brew install ffmpeg）。
//
//   node site/show/export.mjs [页面] [输出]
//   默认：页面 site/show/index.html，输出 site/out/film.mp4
//
// 页面要挂 window.film = { duration, fps, seek(t) }，准备好之后给 body 标 data-ready；seek 只看 t，同一个 t 永远是同一帧。
//   AT=12.5,30,41 node … [页面] 拼图.jpg：不出视频，只截这几个时刻（全片的秒），拼成一张三列的图，用来检查镜头。
// 脚本自己从仓库根目录起一个静态服务（页面要读 ui/ 下的 three 和手柄模型）。
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFile, rmSync, writeFileSync } from 'node:fs'
import http from 'node:http'
import { tmpdir } from 'node:os'
import { dirname, extname, join, normalize, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const page = process.argv[2] ?? 'site/show/index.html', out = resolve(process.argv[3] ?? join(root, 'site/out/film.mp4'))
const W = 1920, H = 1080

const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.glb': 'model/gltf-binary', '.png': 'image/png', '.svg': 'image/svg+xml' }
const server = http.createServer((req, res) => {
  const file = normalize(join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname)))
  if (!file.startsWith(root)) return res.writeHead(403).end()
  readFile(file, (err, data) => err ? res.writeHead(404).end('not found') : res.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream' }).end(data))
})
await new Promise(done => server.listen(0, '127.0.0.1', done))
const origin = `http://127.0.0.1:${server.address().port}`

const chromePath = [process.env.CHROME, '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/Applications/Chromium.app/Contents/MacOS/Chromium'].find(p => p && existsSync(p))
if (!chromePath) throw new Error('找不到 Chrome：用 CHROME=/path/to/chrome 指一个')
const profile = mkdtempSync(join(tmpdir(), 'film-'))
const chrome = spawn(chromePath, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--lang=zh-CN', '--no-first-run', '--hide-scrollbars', '--mute-audio', '--enable-unsafe-swiftshader', '--use-angle=swiftshader', `--window-size=${W},${H}`, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
const ws = await new Promise((done, fail) => { let text = ''; chrome.stderr.on('data', c => { text += c; const m = text.match(/DevTools listening on (ws:\/\/\S+)/); if (m) done(m[1]) }); chrome.on('exit', code => fail(new Error(`Chrome 退出了（${code}）`))) })
const target = (await (await fetch(`http://127.0.0.1:${new URL(ws).port}/json/list`)).json()).find(t => t.type === 'page')
const socket = new WebSocket(target.webSocketDebuggerUrl), waiting = new Map()
let next = 0
await new Promise(done => socket.addEventListener('open', done))
socket.addEventListener('message', e => { const m = JSON.parse(e.data); if (m.id && waiting.has(m.id)) { const [ok, bad] = waiting.get(m.id); waiting.delete(m.id); m.error ? bad(new Error(m.error.message)) : ok(m.result) } })
const send = (method, params = {}) => new Promise((ok, bad) => { const id = ++next; waiting.set(id, [ok, bad]); socket.send(JSON.stringify({ id, method, params })) })
const run = async expression => { const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text); return r.result.value }

try {
  await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false })
  await send('Page.navigate', { url: `${origin}/${page}?t=0` })
  for (let i = 0; !(await run('document.body?.dataset.ready === "1" && !!window.film').catch(() => false)); i++) { if (i > 1200) throw new Error('页面一直没准备好'); await new Promise(r => setTimeout(r, 100)) }
  const { duration, fps } = await run('({ duration: film.duration, fps: film.fps })'), frames = Math.round(duration * fps)
  if (process.env.AT) {
    const times = process.env.AT.split(',').map(Number), dir = mkdtempSync(join(tmpdir(), 'at-'))
    for (const [i, t] of times.entries()) {
      await run(`film.seek(${t}); new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))`)
      writeFileSync(join(dir, `${String(i).padStart(3, '0')}.png`), Buffer.from((await send('Page.captureScreenshot', { format: 'png' })).data, 'base64'))
    }
    const cols = Math.min(3, times.length), rows = Math.ceil(times.length / cols)
    await new Promise((ok, bad) => spawn('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', '1', '-i', join(dir, '%03d.png'), '-vf', `scale=640:-1,tile=${cols}x${rows}`, '-frames:v', '1', out], { stdio: 'inherit' }).on('exit', c => c ? bad(new Error('ffmpeg')) : ok()))
    console.log(`${times.length} 张 → ${out}`); process.exit(0)
  }
  mkdirSync(dirname(out), { recursive: true })
  const ffmpeg = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(fps), '-c:v', 'png', '-i', '-', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '16', '-movflags', '+faststart', out], { stdio: ['pipe', 'inherit', 'inherit'] })
  const closed = new Promise((ok, bad) => ffmpeg.on('exit', code => code ? bad(new Error(`ffmpeg 退出了（${code}）`)) : ok()))
  for (let n = 0; n < frames; n++) {
    await run(`film.seek(${n / fps}); new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))`)
    const shot = await send('Page.captureScreenshot', { format: 'png', clip: { x: 0, y: 0, width: W, height: H, scale: 1 } })
    if (!ffmpeg.stdin.write(Buffer.from(shot.data, 'base64'))) await new Promise(r => ffmpeg.stdin.once('drain', r))
    if (n % fps === 0) process.stdout.write(`\r${n} / ${frames} 帧`)
  }
  ffmpeg.stdin.end(); await closed
  console.log(`\r${frames} 帧 → ${out}`)
} finally {
  socket.close(); chrome.kill(); server.close(); setTimeout(() => rmSync(profile, { recursive: true, force: true }), 500)
}
