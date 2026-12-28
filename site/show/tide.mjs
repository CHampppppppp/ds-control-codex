// 三段多体动力学，烘成轨迹存在 tide/：smash 手柄砸散一块键盘；dive 手柄扎进一池图形；wave 图形像潮水一样漫过整屏。
// 横屏竖屏各一份。改了 flight.js、smash.js 里的飞法或者这里的数，就重跑一遍：node tide.mjs（一两分钟）
import { writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createWorld, SHAPES } from './physics.js'
import { plunge, surf, curve, DIVE, SURFACE, SURGE } from './flight.js'
import { KEYS, TILT, ROLL, UP, FAR, FREE, END, KNOCKS, boardOf, unitOf, floaters, land, takeoff, SPIN } from './smash.js'
import { blend, part } from './kit.js'
const here = join(dirname(fileURLToPath(import.meta.url)), 'tide'), only = process.argv[2]; mkdirSync(here, { recursive: true })
let seed = 1; const r = (a = 1, b = 0) => { seed = seed * 16807 % 2147483647; return b + (a - b) * seed / 2147483647 }, KIND = ['triangle', 'circle', 'square', 'cross', 'tile']
const turnQ = () => { const u = r(), a = r() * 6.283, b = r() * 6.283; return [Math.sqrt(1 - u) * Math.sin(a), Math.sqrt(1 - u) * Math.cos(a), Math.sqrt(u) * Math.sin(b), Math.sqrt(u) * Math.cos(b)] }
const euler = ([x, y, z]) => { const c1 = Math.cos(x / 2), c2 = Math.cos(y / 2), c3 = Math.cos(z / 2), s1 = Math.sin(x / 2), s2 = Math.sin(y / 2), s3 = Math.sin(z / 2); return [s1 * c2 * c3 + c1 * s2 * s3, c1 * s2 * c3 - s1 * c2 * s3, c1 * c2 * s3 + s1 * s2 * c3, c1 * c2 * c3 - s1 * s2 * s3] }
/** 把手柄摆到 pose 说的地方，速度从前后两步算出来，撞上去才有力气 */
const carry = (b, pose, dt) => { const p = [pose.x, -pose.y, pose.z ?? 0], q = euler(pose.r); if (b.last) { b.v = p.map((v, i) => (v - b.last[i]) / dt); const [ax, ay, az, aw] = q, [bx, by, bz, bw] = b.lastQ, s = ax * bx + ay * by + az * bz + aw * bw < 0 ? -1 : 1, k = 2 * s / dt; b.w = [k * (ax * bw - aw * bx - ay * bz + az * by), k * (ay * bw - aw * by - az * bx + ax * bz), k * (az * bw - aw * bz - ax * by + ay * bx)] } b.last = p; b.lastQ = q; b.p = [...p]; b.q = q }
const FPS = 30, SUB = 4
function bake(name, world, frames, before, fine) { // fine：转角存得细一点，慢慢转的东西才不会一格一格跳
  const list = world.bodies.filter(b => !b.moved), wide = fine ? 14 : 10, out = Buffer.alloc(list.length * frames * wide), t0 = Date.now()
  for (let f = 0; f < frames; f++) {
    list.forEach((b, i) => { const at = (f * list.length + i) * wide; b.p.forEach((v, j) => out.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(v * 6))), at + j * 2)); const s = b.q[3] < 0 ? -1 : 1; b.q.forEach((v, j) => fine ? out.writeInt16LE(Math.round(v * s * 32767), at + 6 + j * 2) : out.writeInt8(Math.round(v * s * 127), at + 6 + j)) })
    for (let n = 0; n < SUB; n++) { before?.((f + n / SUB) / FPS, 1 / FPS / SUB); world.advance(1 / FPS / SUB) }
  }
  const head = Buffer.from(JSON.stringify({ frames, fps: FPS, fine: fine || undefined, bodies: fine ? list.length : list.map(b => [b.shape === 'pad' ? 5 : KIND.indexOf(b.shape), Math.round(b.size), b.tint ?? 0]) })), len = Buffer.alloc(4); len.writeUInt32LE(head.length)
  writeFileSync(join(here, name + '.bin'), Buffer.concat([len, head, out])); console.log(name, list.length, '个', frames, '帧', out.length, '字节', Date.now() - t0, 'ms')
}
const wall = (w, x, z0, z1) => { w.plane([0, 0, 1], z0, 0.3); w.plane([0, 0, -1], -z1, 0.3); if (x) { w.plane([1, 0, 0], -x); w.plane([-1, 0, 0], -x) } }

// 键帽：两排球，键越宽球越多。撞它的手柄是立着的，把手要伸到底
const cap = w => { const name = 'key' + w, half = (w - 0.1) / 2 - 0.3, n = Math.max(2, Math.ceil(2 * half / 0.36) + 1); SHAPES[name] ??= Array.from({ length: n * 2 }, (_, i) => [-half + 2 * half * (i >> 1) / (n - 1), i % 2 ? 0.15 : -0.15, 0, 0.3]); return name }
SHAPES.upright = [[0, 0.1, 0, 0.17], [-0.2, 0.08, 0, 0.17], [0.2, 0.08, 0, 0.17], ...[-1, 1].flatMap(s => [[s * 0.33, 0.04, 0, 0.14], [s * 0.35, -0.09, 0, 0.11], [s * 0.34, -0.19, 0, 0.09], [s * 0.3, -0.26, 0, 0.07]])]
/** 砸键盘：键一个个等震动传到了才松开；晃完以后桌面没了，留下的几个飘到自己的地方，其余的往外散 */
function smash(v, tag) {
  const unit = unitOf(v), k = unit / 108, board = boardOf(v), C = [board.x, -board.y, board.z], g = [0, 0, 0], w = createWorld({ gravity: g, friction: 0.5, bounce: 0.28, step: 1 / 240 }), flat = euler([TILT, 0, ROLL]), stay = new Map(floaters(v).map(s => [s.key, s])); seed = 5
  const c = Math.cos(ROLL), s = Math.sin(ROLL), spot = (x, y, up = 0) => { const X = (x * c - y * s) * unit, Y = (x * s + y * c) * unit; return C.map((o, i) => o + (i ? 0 : X) + FAR[i] * Y + UP[i] * up) }
  const table = w.plane(UP, UP.reduce((a, n, i) => a + n * C[i], 0) - 0.3 * unit), foot = spot(0, -2.1), keys = KEYS.map(({ w: wide, x, y }) => w.add({ shape: cap(wide), size: unit, p: spot(x, y), q: flat })), home = keys.map(b => [...b.p]), far = home.map(p => Math.hypot(...p.map((a, i) => a - foot[i]))), loose = keys.map(() => false), hero = v.tall ? { x: 0, y: v.vh * 0.1, w: 960, r: [0.42, 0, -0.12] } : { x: 330, y: 150, w: 940, r: [0.42, -0.12, -0.12] }
  const pad = w.add({ shape: 'upright', size: 9.6 * unit, p: [0, 9000, 0], moved: true }), poseAt = t => t > FREE - 0.06 ? blend(land(FREE, v), hero, takeoff(t)) : land(t, v), top = 2700 * k; let now = 0, felt = 0
  w.force = (b, h) => {
    const i = keys.indexOf(b), t = now
    if (!loose[i]) { if (t < far[i] / (3000 * k)) { b.p = [...home[i]]; b.q = [...flat]; b.v = [0, 0, 0]; b.w = [0, 0, 0]; return } loose[i] = true; const d = far[i] / unit, out = home[i].map((a, j) => (a - foot[j]) / (far[i] || 1)); for (let j = 0; j < 3; j++) { b.v[j] = k * (UP[j] * (720 + 1500 * Math.exp(-d / 3.4)) * r(1.3, 0.6) + out[j] * (240 + 900 * Math.exp(-d / 4))); b.w[j] = r(11, -11) * (0.35 + Math.exp(-d / 6)) } }
    if (t < FREE) { for (let j = 0; j < 3; j++) b.v[j] -= UP[j] * 5200 * k * h } else { // 桌面没了
      const s = stay.get(i), on = part(t, FREE, FREE + 0.5)
      if (s) { const goal = [s.x, -s.y, s.z], K = 15 * on; for (let j = 0; j < 3; j++) { b.v[j] += (K * (goal[j] - b.p[j]) - 7.6 * on * b.v[j]) * h; b.w[j] += (SPIN(i)[j] - b.w[j]) * 1.6 * on * h } }
      else { const a = [b.p[0] - C[0], (b.p[1] - C[1]) * 1.2 + 160 * k, 60 * k], l = Math.hypot(...a) || 1; for (let j = 0; j < 3; j++) b.v[j] += a[j] / l * 6200 * k * on * h }
    }
    const l = Math.hypot(...b.v); if (l > top) for (let j = 0; j < 3; j++) b.v[j] *= top / l; const m = Math.hypot(...b.w); if (m > 22) for (let j = 0; j < 3; j++) b.w[j] *= 22 / m
  }
  bake('smash' + tag, w, Math.round(END * FPS) + 1, (t, h) => {
    now = t; carry(pad, poseAt(t), h); if (t >= FREE && table.d > -1e5) { table.d = -1e6; for (const b of keys) for (let j = 0; j < 3; j++) b.v[j] += UP[j] * r(420, 200) * k }
    while (KNOCKS[felt + 1] && t >= KNOCKS[felt + 1][0]) { const [, hard] = KNOCKS[++felt]; keys.forEach((b, i) => { const d = Math.hypot(...b.p.map((a, j) => a - foot[j])) / unit; for (let j = 0; j < 3; j++) { b.v[j] += UP[j] * 1500 * hard * Math.exp(-d / 5) * r(1.2, 0.5) * k; b.w[j] += r(8, -8) * hard } }) }
  }, true)
}

for (const tall of [false, true]) {
  const v = tall ? { tall, vw: 1080, vh: 1920 } : { tall, vw: 1600, vh: 900 }, X = v.vw / 2, Y = v.vh / 2, tag = tall ? '-v' : '-h'
  if (!only || only === 'smash') smash(v, tag)
  if (!only || only === 'dive') { // 水面是一层漂着的图形：沉下去的部分越多，往上的浮力越大
    const w = createWorld({ gravity: [0, -2600, 0], friction: 0.25, bounce: 0.2 }), wide = X + 260; seed = 11; wall(w, wide, -360, 250)
    w.force = (b, h) => { const deep = Math.min(1, Math.max(0, (b.size - b.p[1]) / (2 * b.size))); b.v[1] += 2600 * 1.75 * deep * h; const d = Math.exp(-(1.5 * deep + 0.05) * h), a = Math.exp(-(2 * deep + 0.1) * h); for (let i = 0; i < 3; i++) { b.v[i] *= d; b.w[i] *= a } }
    for (let i = 0, n = tall ? 190 : 230; i < n; i++) w.add({ shape: KIND[i % 5], size: r(tall ? 86 : 78, 40), p: [r(wide, -wide) * 0.95, r(240, -260), r(210, -310)], q: turnQ() }).tint = Math.floor(r(6))
    w.advance(3); const pad = w.add({ shape: 'pad', size: 560, p: [0, 5000, 0], moved: true }), GAP = 2
    const from = tall ? { x: 0, y: v.vh * 0.27, w: 780, r: [0.4, 0, 0.02] } : { x: v.vw * 0.29, y: 150, w: 640, r: [0.46, -0.12, 0.03] }, to = tall ? { x: 0, y: v.vh * 0.24, w: 860, r: [0.34, 0.1, -0.05] } : { x: v.vw * 0.24, y: 120, w: 780, r: [0.36, -0.22, -0.07] }
    bake('dive' + tag, w, 100, (t, h) => { const g = curve(DIVE, Math.min(t + 0.6, 2.4)), sea = (GAP - SURFACE - g * GAP) * v.vh - Y, P = plunge(Math.min(t + 0.6, 2.4), from, to, v); carry(pad, { ...P, y: P.y - sea }, h) })
  }
  if (!only || only === 'wave') { // 先在画面左边堆好一道浪：前低后高，再放开。越高的地方跑得越快，浪头会往前卷
    const g = [0, -2000, 0], w = createWorld({ gravity: g, friction: 0.16, bounce: 0.15 }), long = tall ? 1900 : 2500, high = v.vh * 1.6, count = tall ? 330 : 340; seed = 23; wall(w, 0, -330, 230)
    w.plane([0, 1, 0], -Y - 60, 0.4); const left = w.plane([1, 0, 0], -X - 260 - long), right = w.plane([-1, 0, 0], X + 260)
    for (let i = 0; i < count; i++) { const at = Math.sqrt(r()) , x = -X - 300 - long * (i / count), top = Math.min(1, 0.35 + 1.6 * i / count, 0.4 + 1.8 * (1 - i / count)); w.add({ shape: KIND[i % 5], size: r(tall ? 124 : 118, 62), p: [x, -Y - 60 + high * top * at, r(170, -270)], q: turnQ() }).tint = Math.floor(r(6)) }
    w.advance(0.7); w.planes.splice(w.planes.indexOf(right), 1); w.planes.splice(w.planes.indexOf(left), 1)
    g[1] = tall ? -900 : -650; const run = tall ? 2300 : 2900; for (const b of w.bodies) { b.v[0] = run * (0.72 + 0.4 * (b.p[1] + Y) / v.vh); b.v[1] += r(500, 0) }
    w.force = (b, h) => { b.v[0] += (run * 1.05 - b.v[0]) * 4 * h }
    const pad = w.add({ shape: 'pad', size: 640, p: [0, 5000, 0], moved: true }), from = tall ? { x: 0, y: v.vh * 0.25, w: 860, r: [0.32, 0, 0.05] } : { x: v.vw * 0.27, y: 40, w: 770, r: [0.34, -0.3, 0.06] }, to = tall ? { x: 0, y: v.vh * 0.2, w: 860, r: [0.34, 0, 0.05] } : { x: v.vw * 0.25, y: 70, w: 780, r: [0.34, -0.26, 0.06] }
    bake('wave' + tag, w, 88, (t, h) => { if (t < 1.05) carry(pad, surf(t, from, to, v), h); else { pad.p = [0, 9000, 0]; pad.v = [0, 0, 0]; pad.w = [0, 0, 0] } }) // 浪头过去以后不再挡着，让后面的流走
  }
}
