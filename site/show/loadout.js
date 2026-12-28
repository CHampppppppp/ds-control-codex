// 装备栏（Loadout），AIDA 那一节里的一段：它把常用的六样一颗颗扔进手柄，按住 L2 + R2，水滴从手柄里冒出来；摇杆指住一颗，松手就打开。
// 样子和手感照应用（ui/src/wheel/Droplets.tsx、overlay.tsx）：六格蜂窝，从上面顺时针排；水滴冒出来的时候连着，长开了才断；指住的变亮、变大，名字开在外侧；松手的时候它跳一下。
import { COPY } from './score.js'
import { GLYPHS } from './glyph-data.js'
import { ACID, INK, BLUE, lerp, clamp, part, out, inn, both, ring, spring, mix, el, put, svg, fit } from './kit.js'

const PUT = Array.from({ length: 6 }, (_, i) => 0.06 + i * 0.1), FLY = 0.34, HOLD = 1, POINT = [1.4, 1.575, 1.75], LET = 2.1 // 都从这一段开始算：一颗颗扔过去、按住 L2 + R2、摇杆扫过三颗、松手
export const LOADOUT = { PUT, FLY, HOLD, POINT, LET, LONG: 2.8 }
const ANGLE = [90, 30, -30, -90, -150, 150].map(a => a * Math.PI / 180), SWEPT = [1, 0, 5] // 摇杆从右上扫到左上，停在左上那颗
// [图标, 装它的那一行命令]，写法照 agent-skill 的 references/wheels.md
const DROPS = [['copy', 'action copy --symbol copy'], ['terminal', 'open com.apple.Terminal --symbol terminal'], ['calendar-days', 'open com.apple.iCal --symbol calendar-days'], ['volume-2', 'action mute --symbol volume-2'], ['mic', 'action snap-memo --symbol mic'], ['git-pull-request', 'open https://… --name PR']]
/** 这一刻聊天窗里那行命令写的是什么 */
export const command = u => 'dsctl wheel put main next ' + DROPS[Math.max(0, PUT.findLastIndex(t => u >= t))][1]
/** 轮盘的中心和大小。手柄就停在中心 */
export const hub = tall => tall ? { x: 0, y: 655, w: 290, far: 215, cell: 60, pick: 72 } : { x: 410, y: 104, w: 285, far: 228, cell: 61, pick: 74 }
/** 摇杆往哪推：先推出去，再沿着圈扫过去，松手就弹回来 */
export const stick = u => {
  const [a, b, d] = POINT, at = u < b ? lerp(ANGLE[1], ANGLE[0], both(part(u, a + 0.06, b))) : lerp(ANGLE[0], ANGLE[5], both(part(u, b + 0.06, d))), far = out(part(u, a - 0.14, a)) * (1 - part(u, LET, LET + 0.08))
  const v = [Math.cos(at) * far, -Math.sin(at) * far]; return { L: v, R: v }
}
/** 手柄跟着动：吃进一颗鼓一下，冒出来的时候一顿，松手一弹 */
export const bump = u => PUT.reduce((v, t) => v + ring(u - t - FLY, 4.5, 11) * 0.05, 0) - ring(u - HOLD, 3, 8) * 0.09 + ring(u - LET, 3.4, 8) * 0.08

export function loadout(root) {
  const art = svg(root, `<defs><filter id="goo" filterUnits="userSpaceOnUse" x="-360" y="-360" width="720" height="720" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="13"/><feColorMatrix values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 22 -9"/></filter></defs><g filter="url(#goo)" fill="#fff"><circle/>${DROPS.map(() => '<circle/>').join('')}</g><g fill="${ACID}">${DROPS.map(() => '<circle/>').join('')}</g>${DROPS.map(([name]) => `<g><circle r="26" fill="#fff"/><g fill="none" stroke="${INK}" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round" transform="translate(-12 -12)">${GLYPHS[name]}</g></g>`).join('')}`, 'cue')
  const [, goo, lit, ...icons] = art.children, [core, ...cells] = goo.children, bright = [...lit.children], name = el('div', 'name on', root, 'PR')
  const P = COPY.pull, win = el('div', 'win', root), head = el('header', '', win), row = el('div', 'pull', win); head.innerHTML = '<i></i><i></i><i></i><b>Pull requests</b>'; row.innerHTML = `<svg viewBox="0 0 24 24">${GLYPHS['git-pull-request']}</svg><b></b><small></small>`; row.children[1].textContent = P[0]; row.children[2].textContent = P[1]

  /** u 从这一段开始算的秒数；from 是聊天窗里那行命令的末尾；gone 0…1 是窗口收走 */
  return (u, tall, from, gone) => {
    const { x, y, far, cell, pick } = hub(tall), on = u > 0 && gone < 1; art.style.display = on && u < LET + 0.4 ? '' : 'none'; win.style.visibility = 'hidden'; name.style.visibility = 'hidden'; if (!on) return
    const now = u < LET + 0.16 ? POINT.findLastIndex(t => u >= t) : -1, chosen = SWEPT[2], shut = inn(part(u, LET + 0.02, LET + 0.24)), swell = out(part(u, HOLD, HOLD + 0.12)) * (1 - shut)
    art.setAttribute('transform', `translate(${x} ${y})`); art.style.transform = `translate(${x}px,${y}px)`; art.removeAttribute('transform'); goo.style.display = u > HOLD && u < LET + 0.26 ? '' : 'none'; core.setAttribute('r', (cell * lerp(1.15, 0.5, both(part(u, HOLD + 0.14, HOLD + 0.4))) * swell).toFixed(1))
    DROPS.forEach((_, i) => {
      const k = spring(u - HOLD - 0.04 - i * 0.022, 9, 8.5), mine = now >= 0 && SWEPT[now] === i, since = mine ? u - POINT[now] : 0, last = i === chosen && u > LET, hop = last ? Math.sin(Math.PI * part(u, LET, LET + 0.17)) : 0
      const r = far * k * (last ? 1 : 1 - shut) + hop * 16, cx = Math.cos(ANGLE[i]) * r, cy = -Math.sin(ANGLE[i]) * r, size = cell * clamp(0.35 + 0.65 * k, 0, 1.12) * (last ? 1 : 1 - 0.6 * shut), big = mine ? lerp(cell, pick, spring(since, 16, 13)) + hop * 12 : 0
      cells[i].setAttribute('cx', cx.toFixed(1)); cells[i].setAttribute('cy', cy.toFixed(1)); cells[i].setAttribute('r', (last ? 0 : size).toFixed(1)); bright[i].setAttribute('cx', cx.toFixed(1)); bright[i].setAttribute('cy', cy.toFixed(1)); bright[i].setAttribute('r', big.toFixed(1))
      // 图标：先从聊天窗扔进手柄，再跟着水滴出来
      const f = part(u, PUT[i], PUT[i] + FLY), [disc] = icons[i].children, flying = f > 0 && f < 1, out0 = u > HOLD && k > 0.05 && (last ? u < LET + 0.17 : shut < 1); icons[i].style.display = flying || out0 ? '' : 'none'; disc.style.display = flying ? '' : 'none'
      if (flying) { const e = f * 0.45 + inn(f) * 0.55, s = (tall ? 2.1 : 1.75) * out(part(f, 0, 0.3)) * (1 - 0.55 * inn(f)); icons[i].setAttribute('transform', `translate(${lerp(from[0] - x, 0, e).toFixed(1)} ${(lerp(from[1] - y, 0, e) - Math.sin(Math.PI * e) * (tall ? 60 : 130) * (i % 2 ? 1 : 0.6)).toFixed(1)}) rotate(${(e * 70 - 70).toFixed(1)}) scale(${s.toFixed(3)})`) }
      else icons[i].setAttribute('transform', `translate(${cx.toFixed(1)} ${cy.toFixed(1)}) scale(${((mine ? big : size) / 25).toFixed(3)})`)
    })
    const at = [x + Math.cos(ANGLE[chosen]) * far, y - Math.sin(ANGLE[chosen]) * far], t = u - POINT[2] - 0.03, n = spring(t, 14, 11); name.style.fontSize = (tall ? 58 : 50) + 'px'; if (t > 0 && u < LET + 0.12) put(name, at[0] - pick - 14 - name.offsetWidth * n, at[1] - name.offsetHeight / 2 * n, n)
    // 松手：那一滴长成一个窗口
    const q = spring(u - LET - 0.1, 8, 7), W = tall ? 860 : 560, H = tall ? 430 : 330, s = lerp(pick * 2 / W, 1, q), F = tall ? 56 : 40; win.style.width = W + 'px'; win.style.height = H + 'px'; if (u < LET + 0.1) return
    win.style.fontSize = F + 'px'; win.style.borderRadius = `${(50 * (1 - part(q, 0, 0.8))).toFixed(1)}%`; win.style.background = mix(ACID, '#ffffff', part(q, 0.1, 0.7)); head.style.opacity = part(q, 0.5, 0.8); row.style.setProperty('--dot', BLUE)
    row.style.fontSize = fit(P[0], F, W - F * 3.4) + 'px'; row.style.transform = `translate(${F * 0.9}px,${64 + (H - 64) / 2}px) translateY(-50%) scale(${spring(u - LET - 0.24, 10, 8).toFixed(3)})`
    win.style.transformOrigin = '0 0'; put(win, lerp(at[0], x, q) - W * s / 2, lerp(at[1], y, q) - H * s / 2 + gone * 1000, s, gone * 9)
  }
}
