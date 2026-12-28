// 背景里的图形：△○□✕ 和 Lucide 图标，粗线圆头，淡淡地压在底色上。有大有小，大的会被画面边缘裁掉；
// 滚动时比前面慢一点，平时慢慢转、慢慢浮；手柄一震，它们跟着从手柄那边被推开一下。谁也不压着谁：layout 摆，glyphs-check.mjs 验。
import { GLYPHS } from './glyph-data.js'
import { pale, clamp } from './kit.js'
const PS = ['triangle', 'circle', 'square', 'cross'], hash = n => { const s = Math.sin(n * 91.7 + 4.3) * 43758.5453; return s - Math.floor(s) }
// 每一节用哪些图标；首屏和「真无线」是 0 和 0.5
export const SETS = {
  0: ['terminal', 'keyboard', 'code-xml', 'mic', 'coffee', 'gamepad-2'], 0.5: ['audio-lines', 'vibrate', 'zap', 'volume-2', 'gamepad-2'],
  1: ['mic', 'message-circle', 'audio-lines', 'terminal', 'corner-down-left', 'send'], 2: ['mouse-pointer-2', 'move', 'hand', 'pointer', 'square-dashed-mouse-pointer'],
  3: ['waves', 'anchor', 'shield-check', 'fish', 'check'], 4: ['sparkles', 'palette', 'sliders-horizontal', 'command', 'terminal', 'zap'],
  5: ['laptop', 'monitor', 'rabbit', 'arrow-left-right', 'server'], 6: ['bell', 'droplet', 'utensils', 'calendar-days', 'eye', 'clock', 'coffee', 'volume-2'],
  7: ['circle-dot', 'git-pull-request', 'lightbulb', 'tag', 'file-text', 'mic'], 8: ['flask-conical', 'dice-5', 'pencil', 'box', 'star'],
  9: ['sun', 'tree-pine', 'leaf', 'bird', 'footprints', 'activity'], 10: ['heart', 'hand-heart', 'heart-pulse', 'users', 'star', 'git-fork', 'gamepad-2'],
}
export const TOWER = { 0: ['layers', 'git-pull-request', 'tag', 'git-fork', 'package', 'rocket', 'gamepad-2'] } // 最底下的版本页
// 实验室那两段画面是透着底色叠上去的，它背后不放图形
export const CLIPS = ({ vh, tall }, page) => (tall ? [[-260, -90, 600], [260, -90, 600]] : [[-470, 150, 540], [-90, 150, 540]]).map(([x, y, size]) => ({ x, y: page(8) * vh * DEPTH + y, size }))
export const CLEAR = ({ X, Y, tall }) => [{ x: 312 - X + (tall ? 60 : 84), y: tall ? 465 - Y : 125, size: 560 }] // 版本页的大数字背后不放图形
// 想摆在哪：[x, y]（半个画面的倍数）、多大。这只是起点，layout 会把会碰上的挪开
const SPOTS = [[-0.98, -0.5, 420], [0.12, 0.98, 500], [0.98, -0.86, 440], [0.94, 0.62, 200], [-0.7, 0.9, 240], [0.62, 0.3, 220], [-0.36, -0.94, 190], [-0.42, 0.42, 150], [0.34, -0.8, 130], [-0.86, 0.22, 120], [0.72, -0.3, 110], [-0.16, -0.36, 110], [0.08, 0.16, 100], [0.4, 0.62, 90]]
export const REACH = 0.56 // 一个图形转到哪个角度都出不去的圆，半径是大小的几成
const ROOM = 54, DEPTH = 0.8 // 两个图形之间至少空多少；背景比前面走得慢，只走八成。同一片背景里大家走得一样快，所以摆开了就永远碰不上

/** 摆放：一个个放下去，和已经放下的（包括上下两节的）碰上了就绕着想去的地方往外找，找不到就缩小一号再找，还不行就不放 */
export function layout(sets, pageAt, { X, Y, vh, tall }, clear = []) {
  const placed = clear.map(c => ({ ...c, world: c.y }))
  Object.entries(sets).map(([at, icons]) => [+at, icons]).sort((a, b) => a[0] - b[0]).forEach(([at, icons], f) => {
    const page = (at === 0.5 ? 1.27 : pageAt(at)) * vh * DEPTH, flip = f % 2 ? -1 : 1, used = new Set()
    SPOTS.forEach(([sx, sy, base], i) => {
      const k = f * 31 + i, x0 = (sx * flip + (hash(k) - 0.5) * 0.12) * X, y0 = (sy + (hash(k + 9) - 0.5) * 0.14) * Y, free = (x, y, r) => placed.every(o => Math.hypot(o.x - x, o.world - (page + y)) > o.size * REACH + r + ROOM)
      const name = i % 2 ? icons.find(n => !used.has(n)) ?? PS[(i + f) % 4] : PS[(i / 2 + f) % 4]
      for (let size = base * (0.85 + 0.35 * hash(k + 3)) * (tall ? 1.05 : 1), found = false; size > 70 && !found; size *= 0.82) for (let n = 0; n < 160 && !found; n++) {
        const a = n * 2.4, far = 26 * Math.sqrt(n), x = x0 + Math.cos(a) * far, y = y0 + Math.sin(a) * far; if (Math.abs(x) > X * 1.06 || Math.abs(y) > Y * 1.06 || !free(x, y, size * REACH)) continue
        placed.push({ at, f, k, name, x, y, world: page + y, size, turn: (hash(k + 5) - 0.5) * 50, spin: PS.includes(name) ? (hash(k + 7) - 0.5) * 9 : 0 }); found = true; if (i % 2) used.add(name)
      }
    })
  })
  return placed.slice(clear.length)
}
/** 这一刻它飘到哪、转到几度：平时慢慢浮；手柄一震，从手柄那边被推开一下 */
export const drift = ({ x, world, k, turn, spin }, { cam, now, kick, P }) => {
  const px = x + Math.sin(now * 0.23 + k) * 8, py = world - cam * DEPTH + Math.sin(now * 0.4 + k * 2) * 9, dx = px - P.x, dy = py - P.y, d = Math.hypot(dx, dy) || 1, push = kick * 26 * clamp(900 / d, 0.6, 1.2)
  return { x: px + dx / d * push, y: py + dy / d * push, turn: turn + spin * now + kick * 6, grow: 1 + 0.04 * kick }
}

export function createGlyphs(parent, pageAt, sets = SETS, clear = () => []) {
  const layer = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); layer.setAttribute('class', 'glyph-field'); parent.append(layer)
  const groups = new Map(Object.keys(sets).map(at => { const g = document.createElementNS(layer.namespaceURI, 'g'); layer.append(g); return [+at, g] })); let items = [], last = ''
  const place = v => { const key = [v.X, v.Y, v.tall].join(); if (key === last) return; last = key; for (const g of groups.values()) g.replaceChildren(); items = layout(sets, pageAt, v, clear(v, pageAt)).map(o => { const n = document.createElementNS(layer.namespaceURI, 'g'); n.innerHTML = GLYPHS[o.name]; groups.get(o.at).append(n); return { ...o, n } }) }
  /** ground(at) 给出那一节现在的底色；kick 是手柄这一刻震得多厉害，P 是它在哪 */
  return ({ cam, X, Y, vh, tall, now, ground, kick, P, hide }) => {
    place({ X, Y, vh, tall })
    for (const [at, g] of groups) { const c = ground(at), light = pale(c); g.style.display = at === 0 && hide ? 'none' : ''; g.setAttribute('stroke', light ? '#0b1026' : '#ffffff'); g.setAttribute('stroke-opacity', light ? 0.075 : 0.15) }
    for (const o of items) {
      const { x, y, turn, grow } = drift(o, { cam, now, kick, P }), seen = Math.abs(y) < Y + o.size; o.n.style.display = seen ? '' : 'none'; if (!seen) continue
      o.n.setAttribute('transform', `translate(${x.toFixed(1)} ${y.toFixed(1)}) rotate(${turn.toFixed(2)}) scale(${(o.size / 24 * grow).toFixed(3)}) translate(-12 -12)`); o.n.setAttribute('stroke-width', o.size > 300 ? 2 : 2.5)
    }
  }
}
