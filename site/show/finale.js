// 结尾。四个人斜着刷进来，手都空着；同一只手柄从左到右挨个跳过去，跳走的时候在每个人手里都留下一只。四只一起响一声。
// 人一收，回到开场那片蓝：把健康的身体，留给更强的模型。只演一遍，停在最后那个样子。
// 片子的最后一声和弦上，二维码弹上来，一格格长出来，再往右抽出两行地址。
import { COPY } from './score.js'
import { INK, ACID, VIOLET, ALERT, PAPER, AMBER, LEAN, clamp, part, out, inn, both, ring, spring, blend, el, put, poly, svg, line, rise, span, fit, sway } from './kit.js'
import { person } from './people.js'
import { SIDE, QUIET, CELLS } from './qr.js'

const IN = 0.05, EACH = 0.13, CATCH = [0.85, 1.4, 1.95, 2.5], HOP = 0.4, ALL = 2.95, LEAVE = 4.1, LAND = 4.9, SAY = 4.65, CODE = SAY + 2.23
export const CUES = { CATCH, ALL, LEAVE, SAY } // 配乐照着这些时刻走（music/music.mjs）
// 四个人：底色、衣服、下身、头、颜色
const PEOPLE = [
  [AMBER, 'long-sleeve', 'standing/sweatpants', 'hijab-1', { skin: '#c58b62', coat: '#ffffff', far: '#dfe3ee', pants: INK, pantsFar: '#050817', shoe: ALERT, hair: VIOLET }],
  [VIOLET, 'turtle-neck', 'sitting/wheelchair', 'short-beard', { skin: '#f0c8a8', coat: AMBER, far: '#d98f1c', pants: '#dfe3ee', pantsFar: '#b7bfd4', shoe: '#ffffff', seat: INK, hair: INK }],
  [ALERT, 'pointing-forward', 'standing/baggy-pants', 'afro', { skin: '#8d5a3c', coat: INK, far: '#050817', pants: '#ffffff', pantsFar: '#d5dcec', shoe: INK, hair: '#3b1710' }],
  [PAPER, 'long-sleeve', 'standing/skinny-jeans', 'top', { skin: '#e9b794', coat: '#0a8f5b', far: '#077a4c', pants: INK, pantsFar: '#050817', shoe: ALERT, hair: '#c9ced9' }],
]

export function finale(back, front, pad, under, tide, code) {
  const root = el('div', 'sec', back), id = 'fin'
  const art = svg(root, `<defs>${PEOPLE.map((_, i) => `<clipPath id="${id}${i}"><polygon/></clipPath>`).join('')}</defs>${PEOPLE.map(([c], i) => `<g clip-path="url(#${id}${i})"><rect x="-2000" y="-3000" width="4000" height="6000" fill="${c}"/></g>`).join('')}`, 'cue')
  const clips = art.querySelectorAll('polygon'), rooms = [...art.children].slice(1), folk = PEOPLE.map(([, body, legs, head, look], i) => Object.assign(person(rooms[i], { body, legs: [legs], head, look }), { legs }))
  const closing = COPY.closing.map((t, i) => line(root, 'huge' + (i ? ' acid' : ''), t)), sub = el('div', 'end strong', root, COPY.sub), all = COPY.all.map(t => el('div', 'end', root, t)), repo = el('a', 'repo', root), credit = el('div', 'end credit', root, COPY.credit); repo.href = 'https://' + COPY.repo; repo.target = '_blank'; repo.rel = 'noopener'; repo.tabIndex = -1; repo.innerHTML = `<svg viewBox="0 0 24 24"><path d="M9 4 3 12l6 8M15 4l6 8-6 8"/></svg><span>${COPY.repo}</span>`
  const card = code && el('div', 'card', root), text = card && el('div', 'where', card), qr = card && svg(card, `<rect x="${-QUIET}" y="${-QUIET}" width="${SIDE + QUIET * 2}" height="${SIDE + QUIET * 2}" fill="#ffffff"/><path fill="${INK}"/>`), cells = qr && qr.lastChild; if (card) { repo.remove(); qr.setAttribute('viewBox', `${-QUIET} ${-QUIET} ${SIDE + QUIET * 2} ${SIDE + QUIET * 2}`); text.innerHTML = `<div><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c5 5 5 13 0 18M12 3c-5 5-5 13 0 18"/></svg><span>${COPY.site}</span></div><div><svg viewBox="0 0 24 24"><path d="M9 4 3 12l6 8M15 4l6 8-6 8"/></svg><span>${COPY.repo}</span></div>` }
  const beat = svg(root, `<g fill="none" stroke="#ffffff">${'<circle/>'.repeat(PEOPLE.length)}</g>`, 'cue').querySelectorAll('circle')

  const buzz = c => ring(c - ALL, 4, 6) + 0.8 * ring(c - ALL - 0.34, 4, 6)
  /** 第 i 个人站在哪。横屏四条竖的，竖屏四条横的 */
  const spot = (i, c, { X, Y, tall }) => {
    const t = c - IN - i * EACH, slide = 1 - out(part(t, 0, 0.5)), leave = inn(part(c, LEAVE + (3 - i) * 0.05, LEAVE + 0.42 + (3 - i) * 0.05)), hit = c - CATCH[i], sit = folk[i].legs.startsWith('sitting'), cheer = both(part(c, ALL, ALL + 0.25)) * (1 - both(part(c, LEAVE - 0.35, LEAVE)))
    const off = (slide - leave) * (tall ? X * 2.6 : Y * 2.6), bump = ring(hit, 2.4, 6), up = i % 2 ? 1 : -1
    const at = tall ? { x: (i % 2 ? 0 : -210) + off * up, y: -Y + (i + 0.5) * (Y / 2) + 800, s: 2.35 } : { x: -X + (i + 0.5) * (X / 2) - 92 - (i === 3 ? 96 : 0), y: Y + 60 + off * up, s: 2.05 }
    if (sit) at.y -= tall ? 157 : 137
    return { off: off * up, place: { ...at, y: at.y + bump * 20 - Math.abs(Math.sin((c - ALL) * 7 + i * 0.6)) * 14 * cheer, legs: folk[i].legs, stretch: 1 - bump * 0.04, lean: tall ? 0 : -1 + bump * 2, nod: 4 - 8 * out(part(hit, -0.25, 0)) + bump * 4 - 4 * cheer, raise: i !== 2 ? 5 + 7 * bump + 9 * cheer : 0 } }
  }
  const held = (i, c, v) => { const [x, y] = folk[i].place(spot(i, c, v).place); return { x: x + (i === 2 ? -44 : -26), y: y - 14, w: v.tall ? 330 : 270, r: [0.34, -0.3 + 0.03 * Math.sin(v.now * 1.7 + i), (i % 2 ? 0.06 : -0.06) + buzz(c) * 0.09] } }
  const last = ({ tall, vh }) => code ? tall ? { x: 0, y: -vh * 0.3, w: 740, r: [0.42, -0.1, -0.1] } : { x: 0, y: -vh * 0.326, w: 344, r: [0.42, -0.12, -0.08] } : tall ? { x: 0, y: -vh * 0.25, w: 860, r: [0.42, -0.1, -0.1] } : { x: 0, y: -vh * 0.285, w: 440, r: [0.42, -0.12, -0.08] }
  const lamp = c => c > ALL && c < ALL + 0.9 ? ACID : '#4f9bff'

  function pose(c, v) {
    const { tall, vh, now } = v, start = tall ? { x: 0, y: -vh * 0.3, w: 620, r: [0.3, 0, 0.1] } : { x: -v.X * 0.6, y: -vh * 0.2, w: 460, r: [0.3, 0.45, -0.1] }, end = sway(last(v), now)
    let p = sway(start, now, 0.4)
    for (let i = 0; i < 4; i++) { // 跳过去：每一下都是一道弧，落进手里停一拍
      const k = part(c, CATCH[i] - HOP, CATCH[i]); if (k <= 0) break
      p = blend(p, held(i, c, v), both(k) * 0.5 + k * 0.5); p.y -= Math.sin(Math.PI * k) * (tall ? 90 : 190); p.x += tall ? Math.sin(Math.PI * k) * 150 * (i % 2 ? 1 : -1) : 0; p.r[2] += Math.sin(Math.PI * k) * 0.2
    }
    const up = part(c, LEAVE - 0.05, LAND); if (up > 0) p = c > LAND + 0.8 ? end : blend(p, end, spring(c - LEAVE + 0.05, 5.5, 5))
    return { pose: p, lit: {}, ground: c > CATCH[0] - 0.3 && c < LEAVE + 0.1 ? INK : null, kick: Math.max(0, buzz(c), code ? ring(c - CODE, 4, 7) : 0) * 0.6, lamp: c > CATCH[0] ? c > LEAVE ? ACID : lamp(c) : null }
  }

  /** 它跳走以后，留在前面几个人手里的那几只 */
  function crowd(c, v) { const left = CATCH.slice(0, 3).flatMap((_, i) => c > CATCH[i + 1] - HOP && c < LEAVE + 0.8 ? [held(i, c, v)] : []); if (left.length) tide.pads(left, lamp(c)) }

  function draw(c, v, P, ty, near) {
    root.style.display = near ? '' : 'none'; if (!near) return
    root.style.transform = `translateY(${ty.toFixed(1)}px)`
    const { X, Y, tall, vw } = v; art.style.display = c > IN && c < LEAVE + 0.7 ? '' : 'none'
    PEOPLE.forEach((_, i) => {
      const { off, place } = spot(i, c, v); folk[i].place(place)
      if (tall) { const h = Y / 2, y0 = -Y + i * h, l = LEAN * X * 0.6; clips[i].setAttribute('points', poly([[-X - 20 + off, y0 + (i ? l : -20)], [X + 20 + off, y0 - (i ? l : 20)], [X + 20 + off, y0 + h - (i < 3 ? l : -20) + 2], [-X - 20 + off, y0 + h + (i < 3 ? l : 20) + 2]])) }
      else { const w = X / 2, l = LEAN * Y, a = -X + i * w, L = i ? 0 : -400, R = i < 3 ? 2 : 400; clips[i].setAttribute('points', poly([[a + l + L - LEAN * off, -Y - 20 + off], [a + w + l + R - LEAN * off, -Y - 20 + off], [a + w - l + R - LEAN * off, Y + 20 + off], [a - l + L - LEAN * off, Y + 20 + off]])) }
    })
    const b = part(c, ALL, ALL + 0.9); beat.forEach((n, i) => { const on = b > 0 && b < 1; n.style.display = on ? '' : 'none'; if (!on) return; const h = held(i, c, v); n.setAttribute('cx', h.x); n.setAttribute('cy', h.y); n.setAttribute('r', (h.w * (0.5 + 0.6 * out(b))).toFixed(1)); n.setAttribute('stroke-width', (18 * (1 - b)).toFixed(1)) })

    // 最后一张：手柄、一句话、它是什么、在哪拿
    const big = Math.min(...COPY.closing.map(t => fit(t, tall ? code ? 132 : 150 : code ? 88 : 104, tall ? vw - 110 : X * 1.72))), y1 = code ? tall ? 60 - big * 2.42 : -164 : tall ? 0 : -86, y2 = y1 + big * 2.42 + (tall ? 50 : code ? 8 : 18), mid = (n, y, size, t) => { const k = spring(c - t, 7, 7); n.style.fontSize = size + 'px'; put(n, -n.offsetWidth / 2, y + (1 - k) * 60, 1, 0, clamp((c - t) / 0.2)) }
    closing.forEach((n, i) => rise(n, c - SAY - i * 0.4, -span(n, big) / 2, y1 + i * big * 1.2, big))
    if (code) where(c, tall, y2)
    if (tall) { mid(sub, y2, fit(COPY.sub, 40, vw - 110, 900), SAY + 1.1); all.forEach((n, i) => mid(n, y2 + 100 + i * 60, 38, SAY + 1.3 + i * 0.12)); if (!code) mid(repo, Y - 206, 44, SAY + 1.8); mid(credit, Y - 78, fit(COPY.credit, 22, vw - 60, 500), SAY + 2.05) }
    else { mid(sub, y2, fit(COPY.sub, 38, X * 1.8, 900), SAY + 1.1); const ws = all.map(n => (n.style.fontSize = '30px', n.offsetWidth)), gap = 14, total = ws.reduce((a, b) => a + b, gap * 2); let x = -total / 2; all.forEach((n, i) => { const t = SAY + 1.3 + i * 0.12, k = spring(c - t, 7, 7); put(n, x, y2 + (code ? 52 : 58) + (1 - k) * 50, 1, 0, clamp((c - t) / 0.2)); x += ws[i] + gap }); if (!code) mid(repo, Y - 132, 34, SAY + 1.8); mid(credit, Y - (code ? 34 : 40), 18, SAY + 2.05) }
  }

  /** 在哪拿：二维码，右边两行地址。top 是它前面那行字从哪开始 */
  function where(c, tall, top) {
    const t = c - CODE, size = tall ? 280 : 204 + 1 / 6, y = top + (tall ? 330 : 118), drop = spring(t + 0.12, 9, 9) // 提前一点起，正好在和弦上到位
    text.style.fontSize = (tall ? 33 : 34) + 'px'; text.style.height = text.style.left = size - 0.5 + 'px'; qr.style.width = qr.style.height = size + 'px'
    const long = text.offsetWidth, open = spring(t - 0.16, 7, 5.5)
    put(card, Math.round(-(size + long) / 2), Math.round(y) + (1 - drop) * 120, 1, 0, t > -0.12 ? 1 : 0); put(qr, 0, 0, 0.4 + 0.6 * drop, (1 - drop) * -14); put(text, 0, 0, 1, 0, t > 0.1 ? 1 : 0)
    text.style.clipPath = `inset(0 ${((1 - clamp(open)) * 100).toFixed(2)}% 0 0)`; [...text.children].forEach((n, i) => { const k = spring(t - 0.26 - i * 0.11, 7, 7); n.style.transform = `translateX(${((1 - k) * -70).toFixed(1)}px)` })
    cells.setAttribute('d', CELLS.map(([x, y]) => { const k = Math.min(1.12, spring(t + 0.02 - (x + y) * 0.009, 16, 13)), s = k > 0.995 && t > 1.2 ? 1 : Math.max(0, k), a = (1 - s) / 2; return s ? `M${(x + a).toFixed(3)} ${(y + a).toFixed(3)}h${s.toFixed(3)}v${s.toFixed(3)}h${(-s).toFixed(3)}z` : '' }).join(''))
  }
  return { pose, draw, crowd }
}
