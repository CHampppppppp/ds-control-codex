// 每一节都用的小工具：曲线、弹簧、摆放、裁切。
export const BLUE = '#0062f2', INK = '#0b1026', ACID = '#d4ff2a', VIOLET = '#4a2bff', GREY = '#c3c8d2', ALERT = '#ff4b26', PAPER = '#f1efe4', PINK = '#ff2e6c', AMBER = '#ffb23e', CYAN = '#19e3ff', GRASS = '#7ae04a' // 每一节的底色都取自应用的预设主题（ui/src/theme/presets.ts）
export const LEAN = Math.tan(12 * Math.PI / 180)
export const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v)), lerp = (a, b, k) => a + (b - a) * k
export const part = (t, a, b) => clamp((t - a) / (b - a))
export const out = k => 1 - (1 - k) ** 4, inn = k => k ** 3, both = k => k < 0.5 ? 4 * k ** 3 : 1 - (-2 * k + 2) ** 3 / 2
export const pop = k => k <= 0 ? 0 : k >= 1 ? 1 : 1 + 2.4 * (k - 1) ** 3 + 1.4 * (k - 1) ** 2 // 过一点头再回来
export const ring = (t, hz, fade) => t <= 0 ? 0 : Math.sin(t * hz * Math.PI * 2) * Math.exp(-t * fade) // 弹簧的余震
/** 从静止起步、冲过一点再落稳的弹簧。a 越大停得越快，b 越大越有弹性 */
export const spring = (t, a, b) => t <= 0 ? 0 : 1 - Math.exp(-a * t) * (Math.cos(b * t) + a / b * Math.sin(b * t))
export const knock = t => t <= 0 ? 0 : Math.exp(-8 * t) * Math.sin(16 * t) // 被碰了一下
export const hex = c => [1, 3, 5].map(i => parseInt(c.slice(i, i + 2), 16))
export const mix = (a, b, k) => { const x = hex(a), y = hex(b); return '#' + x.map((v, i) => Math.round(lerp(v, y[i], clamp(k))).toString(16).padStart(2, '0')).join('') }
export const blend = (a, b, k) => ({ x: lerp(a.x, b.x, k), y: lerp(a.y, b.y, k), z: lerp(a.z ?? 0, b.z ?? 0, k), w: lerp(a.w, b.w, k), r: a.r.map((v, i) => lerp(v, b.r[i], k)) })
/** 一串 [时刻, 姿势]，顺着曲线一口气走完，中间不停顿；只在两头慢下来 */
export const track = (list, t) => {
  let i = 0; while (i < list.length - 2 && t > list[i + 1][0]) i++
  const flat = p => [p.x, p.y, p.z ?? 0, p.w, ...p.r], [t0, a] = list[i], [t1, b] = list[i + 1], h = t1 - t0, s = part(t, t0, t1)
  const slope = k => k <= 0 || k >= list.length - 1 ? flat(a).map(() => 0) : flat(list[k + 1][1]).map((v, n) => (v - flat(list[k - 1][1])[n]) / (list[k + 1][0] - list[k - 1][0]) * h)
  const A = flat(a), B = flat(b), sa = slope(i), sb = slope(i + 1), v = A.map((_, n) => A[n] * (1 + 2 * s) * (1 - s) ** 2 + sa[n] * s * (1 - s) ** 2 + B[n] * s * s * (3 - 2 * s) + sb[n] * s * s * (s - 1))
  return { x: v[0], y: v[1], z: v[2], w: v[3], r: v.slice(4) }
}

export const el = (tag, cls, parent, text) => { const n = document.createElement(tag); n.className = cls; if (text != null) n.textContent = text; parent.append(n); return n }
export const put = (n, x, y, s = 1, r = 0, o = 1) => { n.style.transform = `translate(${x.toFixed(2)}px,${y.toFixed(2)}px) rotate(${r.toFixed(2)}deg) scale(${s.toFixed(4)})`; n.style.opacity = o; n.style.visibility = o <= 0.001 ? 'hidden' : 'visible' }
/** 以自己的中心为准放一个字：turn 是转角，stretch 沿 dir 方向拉长（越快越长），另一个方向同时变瘦 */
export const putGlyph = (n, x, y, size, s, turn, dir, stretch, o) => { n.style.transform = `translate(${x.toFixed(2)}px,${y.toFixed(2)}px) rotate(${dir.toFixed(3)}rad) scale(${stretch.toFixed(4)},${(1 / stretch).toFixed(4)}) rotate(${(turn - dir).toFixed(3)}rad) scale(${s.toFixed(4)}) translate(-50%,-50%)`; n.style.visibility = o ? 'visible' : 'hidden' }
export const poly = pts => pts.map(p => p.map(v => v.toFixed(1)).join(',')).join(' ')
export const clip = (n, pts) => { n.style.clipPath = `polygon(${pts.map(p => p.map(v => v.toFixed(1) + 'px').join(' ')).join(',')})` }
export const svg = (parent, inner, cls = '') => { const n = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); n.innerHTML = inner; n.setAttribute('class', cls); parent.append(n); return n }
export const line = (parent, cls, text) => { const box = el('div', 'line ' + cls, parent), glyphs = [...text].map(c => el('span', '', box, c === ' ' ? '\u00a0' : c)); return { box, glyphs } }
// 量字宽：中文一个字一个身位，英文每个字母都不一样。单位是字号的倍数
let ruler = null
export const wide = (text, weight = 900) => { ruler ??= document.createElement('canvas').getContext('2d'); ruler.font = `${weight} 100px Lat, Hei`; return ruler.measureText(text).width / 100 }
/** 每个字的中心在哪（字号的倍数），排成一行时用 */
export const ems = (text, weight) => [...text].map((c, i) => (wide(text.slice(0, i), weight) + wide(text.slice(0, i + 1), weight)) / 2)
/** 放得下就用 size，放不下就缩到 room 那么宽 */
export const fit = (text, size, room, weight) => Math.min(size, room / Math.max(0.1, wide(text, weight)))
/** 会飞的字：几行话拆成一个个字，x 是在行里的位置（字号的倍数） */
export const speech = (parent, rows) => rows.flatMap((row, r) => { const xs = ems(row); return [...row].map((c, i) => ({ n: el('span', 'said', parent, c === ' ' ? '\u00a0' : c), r, i, x: xs[i], end: xs[i] + (xs[i] - (i ? wide(row.slice(0, i)) : 0)) })) })
/** 这一行用这个字号有多宽 */
export const span = (l, size) => { l.box.style.fontSize = size + 'px'; return l.box.offsetWidth }
/** 标题一个字接一个字从线下面冒出来，带点弹。t 是从开始算的秒数；gone 0…1 是收回去 */
export const rise = (l, t, x, y, size, o = 1, gone = 0) => {
  l.box.style.fontSize = size + 'px'; put(l.box, x, y, 1, 0, t <= 0 || gone >= 1 ? 0 : o)
  l.glyphs.forEach((n, i) => { const k = spring(t - i * Math.min(0.055, 0.6 / l.glyphs.length), 6.5, 6.5), g = inn(part(gone, i / l.glyphs.length * 0.4, 0.6 + i / l.glyphs.length * 0.4)); n.style.transform = `translateY(${((1 - k) * 132 - g * 132).toFixed(2)}%) rotate(${((1 - k) * (i % 2 ? -14 : 16)).toFixed(2)}deg)` })
}
export const sway = (p, now, k = 1) => ({ ...p, y: p.y + Math.sin(now * 1.1) * 12 * k, r: [p.r[0] + Math.sin(now * 0.6) * 0.05 * k, p.r[1] + Math.sin(now * 0.8) * 0.13 * k, p.r[2] + Math.sin(now * 0.5) * 0.03 * k] })
/** 用一条直线把多边形切开，留下 a→b 左手边的那一半 */
export const half = (pts, a, b) => {
  const side = p => (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]), keep = []
  pts.forEach((p, i) => { const q = pts[(i + 1) % pts.length], s = side(p), t = side(q); if (s <= 0) keep.push(p); if (s * t < 0) { const k = s / (s - t); keep.push([lerp(p[0], q[0], k), lerp(p[1], q[1], k)]) } })
  return keep
}
/** 按键图标，和应用里画的一样：圆底里的符号 */
export const KEY = { cross: '<svg viewBox="-12 -12 24 24"><circle r="12"/><path d="M-4.4-4.4 4.4 4.4M4.4-4.4-4.4 4.4"/></svg>', circle: '<svg viewBox="-12 -12 24 24"><circle r="12"/><circle r="5.2" class="o"/></svg>' }
/** 一个字从手柄里游到自己的位置：t 出口多久了，from 从哪来，home 落在哪，high 中间往上绕多高。给出 putGlyph 要的那几个数 */
export const swim = (t, from, home, high, k) => {
  const at = t => { const e = spring(t, 5.6, 3.6); return [lerp(from[0], home[0], e), lerp(from[1], home[1], e) - Math.sin(Math.PI * clamp(e)) * high] }
  const [x, y] = at(t), [bx, by] = at(t - 0.02), speed = t > 0.02 ? Math.hypot(x - bx, y - by) / 0.02 : 0
  return { x, y, s: 0.12 + 0.88 * spring(t, 5, 5.6), turn: (k % 2 ? -1 : 1) * 0.5 * Math.exp(-3.6 * Math.max(0, t)) * Math.cos(6.5 * t), dir: Math.atan2(y - by, x - bx), stretch: 1 + Math.min(0.2, speed / 11000) }
}
/** 底色是深是浅 */
export const pale = c => { const [r, g, b] = hex(c); return (r * 0.3 + g * 0.59 + b * 0.11) / 255 > 0.62 }
/** 按下去的键一圈圈亮：TAPS 是 [键, 第几秒, 按多久] */
export const held = (taps, c) => { const lit = {}; for (const [k, t, d] of taps) { const v = Math.min(part(c, t, t + 0.05), 1 - part(c, t + d, t + d + 0.1)); if (v > 0) lit[k] = Math.max(lit[k] ?? 0, v) } return lit }
/** 每按一下，手柄跟着点一下头：肩键往后、十字键往那边、面键往下 */
export const nudge = (p, taps, c) => { for (const [key, t] of taps) { const v = ring(c - t, 2.5, 6.8); if (!v) continue; if (key === 'right' || key === 'left') { const s = key === 'right' ? 1 : -1; p.r[1] += v * 0.3 * s; p.x += v * 20 * s } else if (key === 'down' || key === 'up') { p.r[0] -= v * 0.26 * (key === 'down' ? 1 : -1); p.y += v * 16 } else if (/^[LR][12]$/.test(key)) { p.r[0] += v * 0.15; p.r[2] += v * (key[0] === 'R' ? 0.08 : -0.08) } else p.y += v * 18 } return p }
/** 键上荡开的圈，和键名标签 */
export const marks = (parent, pad, taps, labels) => {
  const rings = svg(parent, taps.map(() => '<circle fill="none"/>').join(''), 'cue').querySelectorAll('circle'), tag = el('div', 'tag cue', parent)
  return (c, ty, color, X = Infinity) => {
    rings.forEach((n, i) => { const [k, t] = taps[i], q = part(c, t + 0.03, t + 0.42); n.style.display = q > 0 && q < 1 ? '' : 'none'; if (q > 0 && q < 1) { const [x, y] = pad.at(k); n.setAttribute('cx', x); n.setAttribute('cy', y - ty); n.setAttribute('r', (22 + 110 * out(q)).toFixed(1)); n.setAttribute('stroke-width', (20 * (1 - q)).toFixed(1)); n.setAttribute('stroke', color) } })
    const say = labels.find(([a, b]) => c > a && c < b); if (!say) return void (tag.style.visibility = 'hidden')
    const [a, b, k, text] = say, [x, y] = pad.at(k), s = spring(c - a, 15, 13) * (1 - inn(part(c, b - 0.14, b))); if (tag.textContent !== text) tag.textContent = text
    put(tag, Math.min(x - tag.offsetWidth / 2, X - 40 - tag.offsetWidth), y - ty - 150, 0.3 + 0.7 * s, 0, s > 0.02 ? 1 : 0)
  }
}
