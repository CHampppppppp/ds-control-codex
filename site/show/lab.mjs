// 实验室那一节的实机画面：不重画，直接拿应用自己的场景（ui/src/lab）一帧一帧渲染出来，垫黑底。舞台上用滤色叠上去，黑的地方就是透明的。
//   air.mp4   空中绘画：createLabScene，一笔画完一颗心，再绕着它转半圈
//   dice.mp4  掷骰子：createDiceView + DiceWorld（应用里那套物理），摇一阵，松手，停稳，亮出结果
// 应用里的场景改了就重跑：node lab.mjs <装好依赖的 ui 目录>（要 playwright、本机的 Chromium 和 ffmpeg）
import { createRequire } from 'node:module'
import { writeFileSync, mkdtempSync, mkdirSync } from 'node:fs'
import { join, resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { execFileSync, spawn } from 'node:child_process'
const here = dirname(fileURLToPath(import.meta.url)), ui = resolve(process.argv[2] ?? join(here, '../../ui')), work = mkdtempSync('/tmp/lab-'), { chromium } = createRequire(import.meta.url)('playwright')
mkdirSync(join(here, 'lab'), { recursive: true })

writeFileSync(join(work, 'entry.ts'), `
import { Vector3 } from 'three'
import { createLabScene } from '${ui}/src/lab/scene'
import { createDiceView } from '${ui}/src/lab/dice/view'
import { DiceWorld } from '${ui}/src/lab/dice/physics'
import { solidsOf } from '${ui}/src/lab/dice/shapes'
import * as current from '${ui}/src/theme/current'
import { presets } from '${ui}/src/theme/presets'
import { nativeBridge } from '${ui}/src/bridge'
;(nativeBridge as any).active = true
;(window as any).app = { Vector3, createLabScene, createDiceView, DiceWorld, solidsOf, current, presets }`)
execFileSync(join(ui, 'node_modules/.bin/esbuild'), [join(work, 'entry.ts'), '--bundle', '--format=iife', `--outfile=${work}/app.js`, '--define:import.meta.env={}', '--define:import.meta.glob=window.__glob', '--log-level=error'], { cwd: ui, env: { ...process.env, NODE_PATH: join(ui, 'node_modules') } })

// 页面里把时钟换成自己拨的，一帧就是三十分之一秒
writeFileSync(join(work, 'index.html'), `<!doctype html><meta charset="utf-8"><style>html,body{margin:0}#box,#host{width:1200px;height:800px;position:relative;overflow:hidden}canvas{display:block}</style><div class="b-full" id="box"><div id="host"></div></div>
<script>
window.__glob = () => ({ '../../locales/zh-Hans.json': {}, '../locales/zh-Hans.json': {} }); let fake = 0, queue = []
performance.now = () => fake; window.requestAnimationFrame = f => queue.push(f); window.cancelAnimationFrame = i => { queue[i - 1] = () => {} }
window.tick = ms => { fake += ms; const q = queue; queue = []; q.forEach(f => f(fake)) }
</script><script src="app.js"></script><script>
const { Vector3, createLabScene, createDiceView, DiceWorld, solidsOf, current, presets } = app, host = document.getElementById('host'), DT = 1 / 30
current.setCurrentTheme(presets.find(p => p.id === 'nightFlight').theme, 'nightFlight')
const both = k => k < 0.5 ? 4 * k ** 3 : 1 - (-2 * k + 2) ** 3 / 2
window.air = () => {
  const s = createLabScene(host), color = '#d4ff2a'; let stroke = null, was = 0
  const heart = t => [16 * Math.sin(t) ** 3 / 17, (13 * Math.cos(t) - 5 * Math.cos(2 * t) - 2 * Math.cos(3 * t) - Math.cos(4 * t)) / 17]
  return i => {
    const k = Math.min(1, i / 50) ** 0.9
    for (let n = 1; n <= 6; n++) {
      const u = was + (k - was) * n / 6, t = -Math.PI + u * Math.PI * 2, [x, y] = heart(t), p = s.project(new Vector3(x * 0.62, y * 0.62 + 0.06, -0.2 * Math.sin(t)), 'pointer'), r = 0.02 + 0.055 * Math.sin(Math.PI * Math.min(1, u * 1.02)) ** 0.6
      if (u > 0 && u < 1) { stroke ??= s.begin(color); if (!stroke.last || stroke.last.distanceTo(p) > 0.012) stroke.add(p, r) }
      s.pen(p, r, color, u > 0 && u < 1)
    }
    was = k; if (i > 48) s.steer(Math.sin(Math.PI * Math.min(1, (i - 48) / 42)) * 1.25, 0, 0, 0, DT); tick(DT * 1000)
  }
}
window.dice = () => {
  let seed = 59 * 7919, told = false, t = 0; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647
  const v = createDiceView(host), w = new DiceWorld('d20', 3, rnd); v.show(solidsOf('d20', 3), 'ruby'); v.box('glass'); v.splitDepth(false); w.toss()
  return i => {
    const shake = i < 42; t += DT; w.advance(DT, [{ accel: shake ? new Vector3(0.5 * Math.sin(t * 13), 0.4 * Math.cos(t * 13), 1) : new Vector3(0, 0, 1), gyro: new Vector3(0, 0, shake ? 0.5 * Math.sin(t * 6.5) : 0) }])
    v.sync(w.bodies, w.box, w.stir, null); const hits = w.impacts.map(h => h.strength); for (const h of w.impacts) if (h.edge) v.flashWall(h.edge, Math.min(0.65, 0.12 + 0.3 * Math.min(1, h.strength / 2))); w.impacts.length = 0
    if (w.settled && w.thrown && !told) { told = true; window.won = i; v.reveal(w.bodies, 'crit') } tick(DT * 1000); return Math.max(0, ...hits)
  }
}
const flat = document.createElement('canvas').getContext('2d'); flat.canvas.width = 1200; flat.canvas.height = 800
// 摇的快慢（13）要和 lab.js 里手柄晃的那一下对上
window.shot = (step, i) => { const hit = step(i) ?? 0; flat.fillRect(0, 0, 1200, 800); flat.drawImage(document.querySelector('canvas'), 0, 0, 1200, 800); return [flat.canvas.toDataURL('image/jpeg', 0.96), hit] }
</script>`)

const b = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--allow-file-access-from-files'] }), feel = {}
await Promise.all([['air', 92], ['dice', 112]].map(async ([name, count]) => {
  const p = await b.newPage({ viewport: { width: 1200, height: 800 } }); p.on('pageerror', e => console.log(name, e.message)); await p.goto('file://' + join(work, 'index.html')); await p.evaluate(`window.step = ${name}()`)
  const movie = spawn('ffmpeg', ['-v', 'error', '-y', '-f', 'image2pipe', '-c:v', 'mjpeg', '-r', '30', '-i', '-', '-c:v', 'libx264', '-crf', '22', '-preset', 'slow', '-g', '15', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', join(here, 'lab', name + '.mp4')], { stdio: ['pipe', 'inherit', 'inherit'] }), hits = []
  for (let i = 0; i < count; i++) { const [url, hit] = await p.evaluate(`shot(step, ${i})`); movie.stdin.write(Buffer.from(url.split(',')[1], 'base64')); hits.push(+hit.toFixed(2)) }
  if (name === 'dice') feel.won = await p.evaluate('window.won')
  movie.stdin.end(); await new Promise(r => movie.on('close', r)); feel[name] = hits
}))
await b.close(); writeFileSync(join(here, 'lab/hits.js'), `// 由 lab.mjs 生成：掷骰子每一帧最重的那一下碰撞有多重\nexport const HITS = ${JSON.stringify(feel.dice)}, WON = ${feel.won} // WON：第几帧停稳、亮出结果\n`)
