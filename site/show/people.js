// 人：Humaaans 的零件（Pablo Stanley）按官方成品的位置叠起来，只换颜色；她的长发是另画的，随风动。
// 不做骨骼动画。一个人只有这几样小动作：整个人歪一歪、压一压、头点一点、拿东西的那条胳膊绕肩膀抬一抬。大的变化靠换姿势，一下子弹过去。
import { PARTS } from './people-parts.js'
import { INK } from './kit.js'

const NS = 'http://www.w3.org/2000/svg', RAD = Math.PI / 180, HAIR = '#9a1b22', DARK = '#6c1118', LIGHT = '#cf3d47'
const SKIN = ['#B28B67', '#997659', '#915B3C', '#784931'], WAS = { '#2F3676': 'pantsFar', '#1F28CF': 'pantsFar', '#5C63AB': 'pants', '#2B44FF': 'pants', '#69A1AC': 'pantsFar', '#89C5CC': 'pants', '#E4E4E4': 'shoe', '#191847': 'shoe', '#C5CFD6': 'seat' }
const NAMED = { 'Coat-Front': 'coat', 'Clothes-Front': 'coat', Clothes: 'coat', 'Coat-Back': 'far', 'Clothes-Back': 'far', Sleeve: 'far', Shirt: 'shirt', Hair: 'hair', hair: 'hair', 'Hair-Back': 'hair', 'Hair-Front': 'hair', 'Front-Wheel': 'seat', Wheel: 'seat', 'Wheel-Stuff': 'seat', Base: 'seat', Seat: 'seat', Hijab: 'hair' }
export const HER = { skin: '#e9b794', coat: '#ffffff', far: '#d5dcec', shirt: INK, pants: '#89c5cc', pantsFar: '#69a1ac', shoe: '#ffffff', seat: INK }

const g = (parent, at = '') => { const n = document.createElementNS(NS, 'g'); if (at) n.setAttribute('transform', at); parent.append(n); return n }
const path = (parent, attrs) => { const n = document.createElementNS(NS, 'path'); for (const k in attrs) n.setAttribute(k, attrs[k]); parent.append(n); return n }
const smooth = pts => { let d = `M${pts[0][0].toFixed(1)} ${pts[0][1].toFixed(1)}`; for (let i = 1; i < pts.length - 1; i++) d += `Q${pts[i][0].toFixed(1)} ${pts[i][1].toFixed(1)} ${((pts[i][0] + pts[i + 1][0]) / 2).toFixed(1)} ${((pts[i][1] + pts[i + 1][1]) / 2).toFixed(1)}`; const l = pts[pts.length - 1]; return d + `L${l[0].toFixed(1)} ${l[1].toFixed(1)}` }
const CAP = 'M91 45C94 39 91 31 83 27C72 22 57 25 51 36C46 45 48 58 54 69L64 71C62 65 63 61 65 59C64 53 69 48 76 47C82 46 87 46 91 45Z'

/** legs 可以给几套，摆的时候说用哪一套。look 里没有 head 的就是她：光头零件加自己画的长发 */
export function person(parent, { body, legs, head, look }) {
  const root = g(parent), lows = {}
  const piece = (into, name) => {
    into.innerHTML = PARTS[name]
    for (const n of into.querySelectorAll('[fill]')) {
      const id = n.dataset.id ?? '', was = n.getAttribute('fill').toUpperCase(); if (id === 'Shade' || was === 'NONE') continue
      const key = SKIN.includes(was) ? 'skin' : id === 'Leg' ? (was === '#191847' ? 'pantsFar' : 'pants') : NAMED[id] ?? (name.startsWith('head') ? 'hair' : WAS[was]); if (key && look[key]) n.setAttribute('fill', look[key])
    }
    return into
  }
  for (const name of legs) lows[name] = piece(g(root, 'translate(0 187)'), 'bottom/' + name)
  const top = g(root), face = g(top), trunk = piece(g(top, 'translate(22 82)'), 'body/' + body), group = trunk.firstElementChild, arm = document.createElementNS(NS, 'g')
  for (const n of [...group.children]) if (n.dataset.id === 'Skin') { // 两只手画在一条路径里，拆开：只有远侧那只跟着胳膊抬
    const subs = n.getAttribute('d').match(/M[^M]+/g); if (subs.length > 1) { const box = subs.map(d => { const p = n.cloneNode(); p.setAttribute('d', d); n.before(p); return p }); n.remove(); const right = p => { const b = p.getBBox(); return b.x + b.width }, far = box.reduce((a, b) => right(b) > right(a) ? b : a); box.forEach(p => { if (p !== far) p.dataset.id = 'Hand' }) }
  }
  const limbs = [...group.children].filter(n => /^(Skin|Coat-Back|Clothes-Back|Sleeve)$/.test(n.dataset.id)); if (limbs.length > 1) { group.prepend(arm); arm.append(...limbs) } // 远侧那条胳膊单独一层：绕肩膀抬
  const skin = trunk.querySelector('[data-id=Skin]'), n = skin.getTotalLength(); let tip = [0, 0]; for (let i = 0; i <= 200; i++) { const p = skin.getPointAtLength(n * i / 200); if (p.x > tip[0]) tip = [p.x, p.y] } // 手尖
  piece(g(face, 'translate(82 0)'), 'head/front/' + (head ?? 'no-hair')); let mass, strands, mane // 头和脖子在衣服底下（官方成品就是这个顺序），脖子从领口里伸出来
  if (!head) { mane = g(top); const h = g(mane, 'translate(82 0)'); // 长发披在衣服外面，跟着头一起动
    mass = path(h, { fill: HAIR }); path(h, { fill: HAIR, d: CAP }); strands = [DARK, LIGHT, DARK, LIGHT].map(c => path(h, { fill: 'none', stroke: c, 'stroke-width': 1.5, 'stroke-linecap': 'round' })) }
  const SHOULDER = [134, 22]

  return {
    root, lows,
    // x、y 是脚下那一点；s 放大；legs 用哪套腿；lean 整个人往后仰几度；nod 低头几度；raise 胳膊抬几度；tall 拉长（同时变瘦）；wind 头发 0 垂着、1 往后飘
    place({ x, y, s, legs, lean = 0, hunch = 0, nod = 0, raise = 0, stretch = 1, wind = 0.2, t = 0 }) {
      const sit = legs.startsWith('sitting'), foot = sit ? 359 : 426, hip = sit ? 262 : 230; for (const k in lows) lows[k].style.display = k === legs ? '' : 'none'
      root.setAttribute('transform', `translate(${x.toFixed(2)} ${y.toFixed(2)}) rotate(${(-lean).toFixed(2)}) scale(${(s / Math.sqrt(stretch)).toFixed(4)} ${(s * stretch).toFixed(4)}) translate(-150 ${-foot})`)
      top.setAttribute('transform', `rotate(${hunch.toFixed(2)} 118 ${hip})`); for (const n of [face, mane]) n?.setAttribute('transform', `rotate(${nod.toFixed(2)} 148 97)`); arm.setAttribute('transform', `rotate(${(-raise).toFixed(2)} ${SHOULDER})`)
      if (mass) { // 长发：一条中线从头顶偏后出发，先往后走，再转向“风和重力合起来的方向”；沿中线给宽度，叠一层波浪
        const N = 30, LONG = 178, spine = [], end = (92 + wind * 62 - nod - hunch + lean) * RAD
        for (let i = 0, px = 66, py = 44; i <= N; i++) { const u = i / N, m = Math.min(1, u / 0.4), a = 178 * RAD + (end - 178 * RAD) * m * m * (3 - 2 * m) + (0.34 + wind * 0.12) * Math.sin(u * 12 - t * (1.3 + 1.6 * 2.2)) * Math.min(1, u * 3.5); spine.push([px, py, a]); px += Math.cos(a) * LONG / N; py += Math.sin(a) * LONG / N }
        const side = q => spine.map(([px, py, a], i) => { const u = i / N, w = Math.max(1.5, 13 + 19 * Math.sin(Math.min(1, u * 2.4) * Math.PI * 0.5) - 29 * (Math.max(0, u - 0.6) / 0.4) ** 1.4) * q + 2.5 * Math.sin(u * 15 - t * 2 + q * 2) * Math.min(1, u * 3) * Math.abs(q); return [px + Math.sin(a) * w, py - Math.cos(a) * w] })
        mass.setAttribute('d', smooth(side(1)) + smooth(side(-1).reverse()).replace('M', 'L') + 'Z'); strands.forEach((p, i) => p.setAttribute('d', smooth(side([-0.55, -0.15, 0.25, 0.6][i]).slice(2, N - 1))))
      }
      // 手尖现在在画面的哪
      const spin = ([px, py], deg, [cx, cy]) => { const c = Math.cos(deg * RAD), q = Math.sin(deg * RAD); return [cx + (px - cx) * c - (py - cy) * q, cy + (px - cx) * q + (py - cy) * c] }
      let p = limbs.length > 1 ? spin(tip, -raise, SHOULDER) : tip; p = spin([p[0] + 22, p[1] + 82], hunch, [118, hip]); p = spin([(p[0] - 150) * s / Math.sqrt(stretch), (p[1] - foot) * s * stretch], -lean, [0, 0]); this.hand = [p[0] + x, p[1] + y]
      // 身上任何一点现在在画面的哪：upper 是跟着上半身弯的
      this.at = (q, upper = true) => { let p = upper ? spin(q, hunch, [118, hip]) : q; p = spin([(p[0] - 150) * s / Math.sqrt(stretch), (p[1] - foot) * s * stretch], -lean, [0, 0]); return [p[0] + x, p[1] + y] }
      return this.hand
    },
  }
}
