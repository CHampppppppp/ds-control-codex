// 背景图形验一遍：任何两个都不许叠在一起。各种画面比例 × 长卷上走到哪 × 飘到哪一刻 × 手柄震不震，把每个图形当成一个转到哪都出不去的圆来量。
//   node glyphs-check.mjs      有叠在一起的就列出来，退出码 1
import { SETS, TOWER, CLEAR, CLIPS, REACH, layout, drift } from './glyphs.js'
import { pageAt } from './score.js'

const SIZES = [[1600, 900], [1600, 1000], [1600, 1200], [2100, 900], [1440, 900], [1080, 1920], [1080, 2340], [1080, 1440]], bad = []; let pairs = 0, total = 0, tightest = Infinity
for (const [name, sets, page, clear] of [['长卷', SETS, pageAt, CLIPS], ['版本页', TOWER, () => 0, CLEAR]]) for (const [vw, vh] of SIZES) {
  const v = { X: vw / 2, Y: vh / 2, vh, tall: vh > vw * 1.05 }, items = layout(sets, page, v, clear(v, page)), end = page(10) * vh; total += items.length
  for (let cam = 0; cam <= end + 1; cam += vh / 4) for (const now of [0, 3.7, 9.1, 17.3, 61]) for (const kick of [0, 1]) for (const P of [{ x: 0, y: 0 }, { x: vw * 0.28, y: 60 }, { x: -vw * 0.35, y: -vh * 0.2 }]) {
    const seen = items.map(o => ({ o, ...drift(o, { cam, now, kick, P }) })).filter(({ o, y }) => Math.abs(y) < vh / 2 + o.size)
    for (let a = 0; a < seen.length; a++) for (let b = a + 1; b < seen.length; b++) { const p = seen[a], q = seen[b], gap = Math.hypot(p.x - q.x, p.y - q.y) - (p.o.size * p.grow + q.o.size * q.grow) * REACH; pairs++; if (gap < tightest) tightest = gap; if (gap < 0) bad.push(`${name} ${vw}×${vh}：第 ${p.o.at} 节 ${p.o.name} 和第 ${q.o.at} 节 ${q.o.name} 叠了 ${(-gap).toFixed(0)}`) }
  }
}
console.log(`${total} 个图形，量了 ${pairs} 对，最近的两个之间还空 ${tightest.toFixed(1)}`); const once = [...new Set(bad)]; once.slice(0, 20).forEach(l => console.log(l)); if (once.length) { console.log('叠在一起的', once.length, '处'); process.exit(1) }
