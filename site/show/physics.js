// 多体动力学：一堆刚体互相撞、挤、滚。每个刚体由几颗球拼成（三角三颗角、圆环一圈、手柄一身两把），球和球之间算接触。
// 逐次冲量法：每一小步先找出所有碰上的球，再来回解几遍法向冲量和摩擦。只在 tide.mjs 里算一遍，烘成轨迹；网页和视频放的是烘好的。
const ringOf = (n, R, r, a0 = 0) => Array.from({ length: n }, (_, i) => [Math.cos(a0 + i / n * Math.PI * 2) * R, Math.sin(a0 + i / n * Math.PI * 2) * R, 0, r])
/** 每种刚体的球：[x, y, z, 半径]，以"半个身位"为 1；手柄以宽度为 1 */
export const SHAPES = {
  triangle: [...ringOf(3, 0.8, 0.3, Math.PI / 2), ...ringOf(3, 0.42, 0.3, -Math.PI / 2)],
  circle: ringOf(7, 0.7, 0.32),
  square: [...ringOf(4, 0.93, 0.3, Math.PI / 4), ...ringOf(4, 0.68, 0.3)],
  cross: [[0, 0, 0, 0.32], ...ringOf(4, 0.86, 0.28, Math.PI / 4), ...ringOf(4, 0.44, 0.28, Math.PI / 4)],
  tile: [[0, 0, 0, 0.55], ...ringOf(4, 0.72, 0.42, Math.PI / 4)],
  pad: [[0, 0.06, 0, 0.2], [-0.27, 0.08, 0, 0.21], [0.27, 0.08, 0, 0.21], [-0.38, -0.14, 0, 0.13], [0.38, -0.14, 0, 0.13]],
}
export function createWorld({ gravity = [0, -2400, 0], bounce = 0.12, friction = 0.45, step = 1 / 120, passes = 8 } = {}) {
  const bodies = [], rotate = (q, v, o) => { const [x, y, z, w] = q, tx = 2 * (y * v[2] - z * v[1]), ty = 2 * (z * v[0] - x * v[2]), tz = 2 * (x * v[1] - y * v[0]); o[0] = v[0] + w * tx + y * tz - z * ty; o[1] = v[1] + w * ty + z * tx - x * tz; o[2] = v[2] + w * tz + x * ty - y * tx }
  const world = {
    bodies, planes: [], force: null,
    /** 静止的面：法线 n、离原点多远 d（n·p ≥ d 的那一侧是空的） */
    plane(n, d, slip = 1) { const p = { n, d, slip }; world.planes.push(p); return p },
    add({ shape, size, p, q = [0, 0, 0, 1], v = [0, 0, 0], w = [0, 0, 0], moved = false }) {
      const parts = SHAPES[shape].map(([x, y, z, r]) => ({ at: [x * size, y * size, z * size], r: r * size, o: [0, 0, 0] })), reach = Math.max(...parts.map(s => Math.hypot(...s.at) + s.r)), mass = moved ? Infinity : (size / 100) ** 3
      const b = { shape, size, p: [...p], q: [...q], v: [...v], w: [...w], parts, reach, im: 1 / mass, ii: moved ? 0 : 1 / (0.45 * mass * reach * reach), moved }; bodies.push(b); return b
    },
    advance(seconds) { for (let n = Math.round(seconds / step); n > 0; n--) one() },
  }
  const cells = new Map()
  function one() {
    for (const b of bodies) {
      if (!b.moved) { b.v[0] += gravity[0] * step; b.v[1] += gravity[1] * step; b.v[2] += gravity[2] * step; world.force?.(b, step) }
      for (const s of b.parts) rotate(b.q, s.at, s.o)
    }
    // 找接触：按格子分箱，只和旁边的格子比
    const hits = [], cell = 2 * Math.max(...bodies.map(b => Math.max(...b.parts.map(s => s.r)))); cells.clear()
    const key = (x, y, z) => (x + 512) * 1048576 + (y + 512) * 1024 + (z + 512)
    bodies.forEach((b, i) => b.parts.forEach(s => {
      const x = b.p[0] + s.o[0], y = b.p[1] + s.o[1], z = b.p[2] + s.o[2]; s.x = x; s.y = y; s.z = z; s.b = b; s.i = i; const cx = Math.floor(x / cell), cy = Math.floor(y / cell), cz = Math.floor(z / cell)
      for (let ax = cx - 1; ax <= cx + 1; ax++) for (let ay = cy - 1; ay <= cy + 1; ay++) for (let az = cz - 1; az <= cz + 1; az++) { const list = cells.get(key(ax, ay, az)); if (list) for (const o of list) {
        if (o.i === i || (b.moved && o.b.moved)) continue; const dx = x - o.x, dy = y - o.y, dz = z - o.z, R = s.r + o.r, d2 = dx * dx + dy * dy + dz * dz; if (d2 >= R * R) continue
        const d = Math.sqrt(d2) || 1, n = [dx / d, dy / d, dz / d]; hits.push(contact(b, o.b, n, R - d, [o.x + n[0] * o.r, o.y + n[1] * o.r, o.z + n[2] * o.r], 1))
      } }
      const k = key(cx, cy, cz), home = cells.get(k); if (home) home.push(s); else cells.set(k, [s])
      if (!b.moved) for (const f of world.planes) { const gap = f.n[0] * x + f.n[1] * y + f.n[2] * z - f.d - s.r; if (gap < 0) hits.push(contact(b, null, f.n, -gap, [x - f.n[0] * s.r, y - f.n[1] * s.r, z - f.n[2] * s.r], f.slip)) }
    }))
    for (let k = 0; k < passes; k++) for (const h of hits) solve(h)
    for (const b of bodies) {
      for (let i = 0; i < 3; i++) b.p[i] += b.v[i] * step
      const [x, y, z, w] = b.q, [a, c, d] = b.w, h = step / 2, q = [x + h * (a * w + c * z - d * y), y + h * (c * w + d * x - a * z), z + h * (d * w + a * y - c * x), w - h * (a * x + c * y + d * z)], l = Math.hypot(...q); b.q = q.map(v => v / l)
    }
  }
  const speed = (b, r, o) => { o[0] = b.v[0] + b.w[1] * r[2] - b.w[2] * r[1]; o[1] = b.v[1] + b.w[2] * r[0] - b.w[0] * r[2]; o[2] = b.v[2] + b.w[0] * r[1] - b.w[1] * r[0] }, va = [0, 0, 0], vb = [0, 0, 0]
  const cross2 = (r, n) => { const x = r[1] * n[2] - r[2] * n[1], y = r[2] * n[0] - r[0] * n[2], z = r[0] * n[1] - r[1] * n[0]; return x * x + y * y + z * z }
  function contact(a, b, n, depth, at, slip) {
    const ra = [at[0] - a.p[0], at[1] - a.p[1], at[2] - a.p[2]], rb = b ? [at[0] - b.p[0], at[1] - b.p[1], at[2] - b.p[2]] : null, k = a.im + a.ii * cross2(ra, n) + (b ? b.im + b.ii * cross2(rb, n) : 0)
    speed(a, ra, va); if (b) speed(b, rb, vb); else vb.fill(0); const vn = (va[0] - vb[0]) * n[0] + (va[1] - vb[1]) * n[1] + (va[2] - vb[2]) * n[2]
    return { a, b, n, ra, rb, mass: 1 / k, push: Math.min(900, 0.18 * Math.max(0, depth - 1) / step) + (vn < -120 ? -vn * bounce : 0), total: 0, drag: friction * slip }
  }
  const kick = (b, r, j, s) => { for (let i = 0; i < 3; i++) b.v[i] += s * j[i] * b.im; b.w[0] += s * b.ii * (r[1] * j[2] - r[2] * j[1]); b.w[1] += s * b.ii * (r[2] * j[0] - r[0] * j[2]); b.w[2] += s * b.ii * (r[0] * j[1] - r[1] * j[0]) }, J = [0, 0, 0]
  function solve(h) {
    const { a, b, n, ra, rb } = h; speed(a, ra, va); if (b) speed(b, rb, vb); else vb.fill(0)
    let x = va[0] - vb[0], y = va[1] - vb[1], z = va[2] - vb[2]; const vn = x * n[0] + y * n[1] + z * n[2], before = h.total; h.total = Math.max(0, before + (h.push - vn) * h.mass); const dj = h.total - before
    x -= vn * n[0]; y -= vn * n[1]; z -= vn * n[2]; const vt = Math.hypot(x, y, z), f = vt > 1e-6 ? Math.min(h.drag * h.total, vt * h.mass * 0.5) / vt : 0
    J[0] = n[0] * dj - x * f; J[1] = n[1] * dj - y * f; J[2] = n[2] * dj - z * f; if (!a.moved) kick(a, ra, J, 1); if (b && !b.moved) kick(b, rb, J, -1)
  }
  return world
}
