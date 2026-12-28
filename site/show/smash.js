// 开头那一下：手柄砸在键盘上，弹起来，两边把手轮流着地晃两下，再离开桌面飘起来。
// 舞台按这条路画手柄，tide.mjs 按它撞那 61 个键：两边用同一份数，撞上的地方才对得上。t 是从砸到的那一刻算的秒数。
import { lerp, part, both } from './kit.js'

export const ROWS = [[1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2], [1.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.5], [1.75, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.25], [2.25, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.75], [1.25, 1.25, 1.25, 6.25, 1.25, 1.25, 1.25, 1.25]]
/** 每个键多宽、在键盘上的哪里（以一个键宽为 1） */
export const KEYS = ROWS.flatMap((row, r) => { let x = -7.5; return row.map(w => { const key = { w, x: x + w / 2, y: 2 - r }; x += w; return key }) })
export const HIT = 2.62 // 手柄砸下来的那一刻，开场以后第几秒
export const TILT = -0.86, ROLL = -0.05, FREE = 0.9, END = 3.1 // 桌面的俯角；第几秒离开桌面；第几秒大家都飘稳了
export const boardOf = ({ tall, vh }) => ({ x: 0, y: tall ? vh * 0.12 : 210, z: -160 }), unitOf = ({ tall, vw }) => tall ? 86 : Math.max(108, vw * 0.066)
/** 桌面朝上的方向，和桌面上往远处去的方向（x 向右，y 向上，z 朝着你） */
export const UP = [0, Math.sin(-TILT), Math.cos(TILT)], FAR = [0, Math.cos(TILT), -Math.sin(-TILT)]

/** 最后留在画面里飘着的几个：[第几个键, x, y（半个画面的倍数）, z, 多大, 离镜头多近] */
const FLOAT = {
  v: [[18, -0.78, -0.78, 100, 130, 0.5], [31, 0.8, -0.62, -100, 100, 0.3], [40, 0.86, 0.1, 300, 150, 0.8], [27, -0.9, 0.16, -200, 90, 0.2], [5, 0.86, 0.56, 200, 120, 0.6], [22, -0.3, 1.0, 420, 170, 0.9], [45, 0.2, -0.93, -300, 80, 0.15]],
  h: [[18, -0.92, -0.1, 260, 150, 0.7], [31, 0.93, -0.72, -200, 120, 0.45], [40, 1.0, 0.66, 420, 170, 0.95], [27, -0.36, 0.05, -500, 90, 0.5], [5, 0.66, -0.97, 200, 120, 0.55], [22, -0.2, 0.95, 560, 200, 1.05], [45, -0.62, -0.96, -200, 96, 0.5], [12, 0.9, -0.3, -700, 110, 0.6], [36, 0.7, 0.93, 100, 110, 0.5]],
}
export const floaters = ({ tall, vw, vh }) => FLOAT[tall ? 'v' : 'h'].map(([key, x, y, z, size, near]) => ({ key, x: x * vw / 2, y: y * vh / 2, z, size, near }))

/** 手柄立在桌上，歪着 lean 的时候，中心离桌面多高：两个把手尖总有一个着地 */
const stand = (w, lean) => (0.32 * Math.cos(lean) + 0.29 * Math.abs(Math.sin(lean))) * w
const HOP = 0.32, TIP = 0.45, ROCK = 0.73 // 砸到弹起来，另一边把手先落地；倒回来；再往那边晃一下
export const KNOCKS = [[0, 1], [HOP, 0.42], [TIP, 0.2], [ROCK, 0.1]] // 每次碰到桌面是第几秒、有多重
export function land(t, v) {
  const unit = unitOf(v), k = unit / 108, w = 9.6 * unit, board = boardOf(v)
  let lean, hop = 0, nod = 0
  if (t < 0) { lean = 0.1 - 0.75 * t; hop = (-5000 * t - 3850 * t * t) * k; nod = 0.9 * t }
  else if (t < HOP) { const s = t / HOP; lean = lerp(0.1, -0.2, s); hop = 4 * 92 * k * s * (1 - s); nod = 0.13 * Math.sin(Math.PI * s) }
  else if (t < TIP) lean = -0.2 * (1 - part(t, HOP, TIP) ** 2)
  else if (t < ROCK) { const s = part(t, TIP, ROCK); lean = 0.14 * 4 * s * (1 - s); nod = -0.05 * Math.sin(Math.PI * s) }
  else { const s = part(t, ROCK, FREE + 0.01); lean = -0.075 * 4 * s * (1 - s) }
  const h = stand(w, lean) + hop - 0.02 * w, y = -board.y + FAR[1] * -2.1 * unit + UP[1] * h, z = board.z + FAR[2] * -2.1 * unit + UP[2] * h
  return { x: board.x + lean * 60 * k, y: -y, z, w, r: [0.71 + nod, -0.55 * lean, -lean] }
}
/** 离开桌面以后，几成到了 to：先沉一下再浮起来，过一点头 */
export const takeoff = t => t <= FREE - 0.06 ? 0 : (s => 1 - Math.exp(-4.6 * s) * (Math.cos(4.2 * s) + 4.6 / 4.2 * Math.sin(4.2 * s)))(t - FREE + 0.06)
/** 飘着的时候慢慢转：每秒绕着哪个方向转多少 */
export const SPIN = i => [-0.08, 0.12, 0.06].map(a => i % 2 ? a : -a)
export const afloat = t => both(part(t, FREE, END - 0.5))
