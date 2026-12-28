// 整片的配乐和音效：放克浩室，每一段的拍子都对着画面里的时刻算出来。时刻从各节的 CUES 里拿，画面改了重跑一次就对上。
// node music.mjs <输出.wav> [zh|en]   （SOLO=drums,bass 只听几层）
import { writeFileSync } from 'node:fs'
import * as S from './synth.mjs'
const [out, lang = 'zh'] = process.argv.slice(2); globalThis.location = new URL(`file:///x/?lang=${lang}`)
const { LENGTH, FLIGHTS, FILM, GUARD, SHOUTED, SPOKEN } = await import('../score.js'), { HIT, KNOCKS } = await import('../smash.js'), { LOADOUT } = await import('../loadout.js')
const [pick, dive, aida, hop, remind, memo, lab, walk, finale] = (await Promise.all('pick dive aida hop remind memo lab walk finale'.split(' ').map(n => import(`../${n}.js`)))).map(m => m.CUES)
const { bus, clamp, lerp, rnd } = S, END = FILM.duration + 0.05, SOLO = process.env.SOLO?.split(',')
const AT = []; LENGTH.reduce((t, l, i) => (AT.push(t), t + l + (FLIGHTS[i]?.at(-1)[0] ?? 0)), 0) // 每一节从第几秒开始
const [, TALK, PICK, DIVE, AIDA, HOP, REMIND, MEMO, LAB, WALK, LAST] = AT, talk = t => TALK + t
const SENT = talk(GUARD.sent), WALL = talk(GUARD.wall), L1 = talk(GUARD.l1), SHOUT = SHOUTED.map(talk), SNAP = LENGTH[0] + 1.4, WATER = DIVE - 1.13, LEAP = WATER - 1.02 // 线绷断；手柄碰到水面；它跳起来
const ASKS = dive.ASK.map(t => DIVE + t), YES = dive.YES.map(t => DIVE + t), CLEAR = DIVE + dive.SENT + 0.04 // 水里的声音到这一刻完全放开：「已提交」盖下去
const RUN = aida.RUN.map(t => AIDA + t), FLIP = RUN[3] + 0.12, LOAD = AIDA + aida.LOAD, OK = AIDA + aida.DONE, MAIL = AIDA + aida.SENT, STAND = WALK + walk.UP, CATCH = finale.CATCH.map(t => LAST + t), SAY = LAST + finale.SAY + 0.03, HOPS = hop.BOUNCE.map(t => HOP + t + hop.LEAP)

const B = Object.fromEntries(['drums', 'bass', 'chords', 'lead', 'wet', 'dly', 'sfx', 'sfxwet'].map(k => [k, bus(END)])), kicks = []
const kick = (t, g, o) => { kicks.push([t, g]); S.kick(B.drums, t, g, { from: 170, to: 50, decay: 8, ...o }) }
const send = (list, fn) => list.forEach(([n, g]) => g && fn(B[n], g)), clap = (t, g = 1, o) => send([['drums', 0.62 * g], ['wet', 0.25 * g]], (b, v) => S.clap(b, t, v, o))
const chord = (t, ns, dur, g, o) => send([['chords', g], ['wet', g * 0.22]], (b, v) => S.stab(b, t, ns, dur, v, o)), mallet = (t, m, g, o) => send([['lead', g], ['dly', g * 0.5], ['wet', g * 0.4]], (b, v) => S.mallet(b, t, m, v, { decay: 6, ...o })), ding = (t, m, g, o) => send([['lead', g], ['wet', g * 0.6], ['dly', g * 0.3]], (b, v) => S.bell(b, t, m, v, o))

// 和声四小节一圈，主旋律八小节：前四小节问，后四小节答。全片只有这一条主旋律，每一节换的是谁来唱
const LOOP = [[38, [65, 69, 72, 76]], [43, [65, 69, 71, 76]], [36, [64, 67, 71, 74]], [45, [64, 67, 72, 76]]], up = ([r, ns], n) => [r + n, ns.map(m => m + n)]
const HOOK = [{ 0: 76, 3: 74, 6: 69, 10: 72, 12: 74 }, { 0: 76, 3: 74, 6: 71, 14: 67 }, { 0: 74, 3: 76, 6: 79, 10: 76, 12: 74 }, { 0: 72, 3: 71, 6: 69 }, { 0: 76, 3: 79, 6: 76, 10: 74, 12: 72 }, { 0: 71, 3: 74, 6: 76, 14: 79 }, { 0: 74, 3: 76, 6: 79, 10: 81, 12: 79 }, { 0: 76, 3: 74, 6: 72, 10: 71, 12: 69 }]
const ANSWER = [{ 2: 81, 5: 79, 8: 76 }, { 2: 79, 5: 76, 8: 74, 11: 71 }, { 2: 79, 5: 83, 8: 79 }, { 2: 76, 5: 79, 8: 81, 14: 81 }]
const SING = { // 谁来唱：t 时刻、音高、一个十六分音符多长、多大声
  full: (t, m, d, g) => { mallet(t, m + 12, 0.52 * g, { pan: 0.15 }); S.lead(B.lead, t, m, d * 1.8, 0.28 * g, { cut: 1800, w: 0.25, pan: -0.15 }) },
  glass: (t, m, d, g) => { mallet(t, m + 12, 0.62 * g, { decay: 4.5, pan: 0.1 }); ding(t, m + 12, 0.16 * g, { pan: -0.2 }); S.lead(B.lead, t, m, d * 1.6, 0.13 * g, { cut: 1300, w: 0.5 }) },
  keys: (t, m, d, g) => { send([['lead', 0.62 * g], ['wet', 0.24 * g], ['dly', 0.12 * g]], (b, v) => S.keys(b, t, m, d * 4, v)); mallet(t, m + 12, 0.24 * g) },
  vox: (t, m, d, g) => { const [a, z] = [['a', 'i'], ['o', 'a'], ['e', 'a'], ['a', 'o']][Math.round(m) % 4]; send([['lead', 0.62 * g], ['wet', 0.24 * g], ['dly', 0.14 * g]], (b, v) => S.vox(b, t, m - 12, d * 2.2, v, { from: a, to: z, slide: m - 14 })); mallet(t, m + 12, 0.2 * g) },
}

/** 一首不断的歌：segs 是一串 [起, 止, 几拍]，快慢可以变，小节一直往下数。bars 是每一小节唱主旋律的第几小节 */
function song(segs, bars, fn, swing = 0.1) {
  let j = 0; const all = segs.reduce((n, s) => n + s[2], 0)
  for (const [t0, t1, n] of segs) { const d = (t1 - t0) / n; for (let i = 0; i < n * 4 - 0.01; i++, j++) { const b = Math.floor(j / 16); fn({ j, k: j % 16, bar: bars[b], next: bars[b + 1] ?? bars[b] + 1, beat: j / 4, left: all - j / 4, d, d16: d / 4, t: t0 + (i / 4) * d + (j % 2 ? swing * d / 4 : 0) }) } }
}
const sing = (c, how, g = 1, tr = 0) => { const m = HOOK[c.bar % 8][c.k]; if (m && g) SING[how](c.t, m + tr, c.d16, g) }
/** 放克浩室的一格。kick / clap / hats / bass / stabs / hook 各给多大，by 是谁唱主旋律，open 是和弦开多亮，tr 整体移调 */
function funk(c, { kick: kk = 1, clap: cl = 1, hats = 1, bass = 1, stabs = 1, hook = 1, by = 'full', answer = 0, open = 1, tr = 0, loop = LOOP } = {}) {
  const { k, t, d16, bar } = c, [r, ns] = up(loop[bar % loop.length], tr), next = loop[(c.next ?? bar + 1) % loop.length][0] + tr
  if (kk && k % 4 === 0) kick(t, 0.95 * kk)
  if (cl && (k === 4 || k === 12)) clap(t, cl)
  if (hats) { if (k % 4 === 2) S.hat(B.drums, t, 0.42 * hats, { decay: 13, fc: 7800 }); S.shaker(B.drums, t, (k % 2 ? 0.16 : 0.26) * hats) }
  const line = { 0: [0, 1.7], 3: [0, 0.8], 6: [12, 0.8], 8: [0, 1.2], 10: [7, 0.8], 11: [12, 0.7], 14: [next - 1 - r + (next <= r - 5 ? 12 : 0), 0.8] }[k]; if (bass && line) S.bass(B.bass, t, r + line[0] + (r > 43 + tr ? -12 : 0), d16 * line[1], 0.95 * bass, { cut: 240, env: line[0] ? 1500 : 850, decay: 15, q: 1.8 })
  const st = { 0: 2.2, 3: 0.9, 6: 0.9, 10: 1.5, 13: 0.7 }[k]; if (stabs && st) chord(t, ns, d16 * st, 1.05 * stabs, { cut: 500 + 800 * open, env: 1300 + 2900 * open, decay: 8, q: 1.2 })
  sing(c, by, hook, tr); const a = answer && ANSWER[bar % 4][k]; if (a) send([['lead', 0.2 * answer], ['dly', 0.2 * answer]], (b, v) => S.lead(b, t, a + tr, d16 * 1.4, v, { cut: 2600, w: 0.5, pan: 0.35 }))
}
const roll = (t0, t1, n, g = 1) => { for (let i = 0; i < n; i++) { const k = i / n; S.snare(B.drums, t0 + (t1 - t0) * (1 - (1 - k) ** 1.6), (0.3 + 0.75 * k) * g, { tone: 200 + 160 * k, decay: 30, fc: 4200 + 2500 * k }) } }
const fill = (c, beats = 1) => { if (c.left <= beats) S.snare(B.drums, c.t, 0.2 + 0.4 * (1 - c.left / beats), { tone: 210 }) }
const hit = (t, [r, ns], g = 1, dur = 0.5) => { kick(t, 0.9 * g); clap(t, 1.2 * g); chord(t, [...ns.slice(1), ns[1] + 12], dur, 0.95 * g, { cut: 1800, env: 5000 }) } // 一记重的，踩在当下的和弦上
S.reseed(11)

// 开场：隔着墙的办公室 → 砸下来 → 晃完两下，句子一出来鼓点和主旋律一起进来
const P0 = (TALK - HIT - 0.72) / 16; for (let j = Math.ceil((HIT - 0.22) / P0 * 4) - 1; j >= 0; j--) { const t = HIT - (j + 1) * P0 / 4, k = (15 - j % 16), [r, ns] = LOOP[3]; if (t < 0 || t > HIT - 0.22) continue; if (k % 4 === 0) kick(t, 0.8); if ([0, 3, 6, 10].includes(k)) S.stab(B.chords, t, ns, 0.2, 0.5, { cut: 700, env: 1500 }); if (k % 8 === 0) S.bass(B.bass, t, r - 12, 0.6, 0.7) }
S.stab(B.chords, HIT, [50, 65, 69, 72, 76], 0.5, 1.1, { cut: 2500, env: 5000, decay: 5, rel: 3 }); S.stab(B.wet, HIT, LOOP[0][1], 0.4, 0.6, { cut: 2500, env: 4000 })
// 说话的时候主旋律换电钢琴轻轻唱，喊一声砸一下。只有「发送」真的停：按住 L1 一路加紧，扣到那堵墙屏住，发出去才炸开
song([[HIT + 0.72, TALK, 16], [TALK, SENT, 13]], [0, 1, 2, 3, 4, 5, 6, 7], c => { if (c.t > L1 - 0.02) return; c.beat < 16 ? funk(c) : funk(c, { by: 'keys', kick: 0.75, clap: 0.35, hats: 0.6, bass: 0.9, stabs: 0.6, open: 0.1 }) })
const P1 = (SENT - TALK) / 13; SHOUT.forEach((t, i) => { const at = TALK + Math.round((t - TALK) / P1 * 4) * P1 / 4; clap(at, 1); chord(at, [[65, 69, 71, 76], [67, 71, 74, 77], [69, 71, 76, 81], [71, 76, 79, 83]][i], i === 3 ? 0.45 : 0.16, 0.95, { cut: 1800, env: 5000 }) }); roll(L1, WALL, 14)
// 发送之后一口气唱到水边，光标那一节多一条应答的旋律。手柄跳起来以后，鼓全停，只剩越来越细的一口气
hit(SENT, LOOP[0]); song([[SENT, WATER, 32]], [0, 1, 2, 3, 4, 5, 6, 7], c => { if (c.t < LEAP - 0.03) funk(c, { answer: c.beat >= 16 ? 0.85 : 0 }) })
S.stab(B.chords, LEAP, [65, 69, 72, 76, 81], WATER - LEAP - 0.12, 0.9, { cut: 900, env: 0, atk: 0.25, rel: 40 }); roll(LEAP + 0.3, WATER - 0.1, 9, 0.5)
// Free Dive：同一段音乐掉进水里，主旋律在水底接着唱。「噔噔噔」的时候让一让，不停
song([[WATER, ASKS[0], 7], [ASKS[0], CLEAR, 11], [CLEAR, AIDA, 8]], [0, 1, 2, 3, 4, 5, 6], c => { funk(c, { bass: c.t < CLEAR ? 1.1 : 1, stabs: c.t < CLEAR ? 1.1 : 1, clap: c.left > 1 ? 1 : 0 }); if (c.left <= 1) S.tom(B.drums, c.t, 57 - 4 * (4 - c.left * 4), 0.6, 0.3) })

// AIDA：速度放下来，半拍的放克。主旋律还是那一条，由它来唱
function slow(c, { chords = 1 } = {}) {
  const { t, k, d16 } = c, [r, ns] = LOOP[c.bar % 4], h = k % 8
  if ([0, 6, 10].includes(k)) kick(t, k ? 0.8 : 1, { decay: 7 }); if (k === 4 || k === 12) { S.snare(B.drums, t, 0.62, { tone: 185, decay: 17 }); clap(t, 0.7) } S.hat(B.drums, t, k % 2 ? 0.15 : 0.28, { decay: h === 6 ? 16 : 55 })
  const line = { 0: [0, 1.6], 3: [0, 0.7], 5: [12, 0.6], 6: [c.bar % 4 === 2 ? 7 : 10, 0.7], 7: [12, 0.7] }[h]; if (line) S.bass(B.bass, t, r + (r < 38 ? 12 : r > 43 ? -12 : 0) + line[0], d16 * line[1], 0.72, { cut: 220, env: 1500, decay: 12, q: 2.2, wave: 'pulse' })
  if (chords && [2, 7].includes(h)) chord(t, ns, d16 * 0.6, 0.8, { cut: 900, env: 4200, decay: 20, q: 1.8 }); if (chords && h === 0) ns.forEach((n, i) => S.keys(B.chords, t + i * 0.008, n, d16 * 6, 0.24, { pan: i * 0.3 - 0.45 }))
}
send([['lead', 0.6], ['wet', 0.35], ['dly', 0.2]], (b, g) => { S.vox(b, AIDA + aida.CALL + 0.05, 57, 0.3, g, { from: 'a', to: 'i', slide: 52 }); S.vox(b, AIDA + aida.CALL + 0.44, 64, 0.42, g, { from: 'e', to: 'a', slide: 62 }); S.vox(b, AIDA + aida.CALL + 0.44, 60, 0.42, g * 0.6, { from: 'e', to: 'a', slide: 57 }) }) // 哎—哒
// 换主题：鼓和贝斯照走，主旋律一拍一拍传下去，换一套画法就换一种音色：八位机、铜管、合成器、铃、电钢琴
const PASS = [[72, 76, 72, 71], [69, 72, 69, 67], [64, 67, 69, 72], [76, 74, 72, 71], [76, 0, 0, 74]], SKIN = [
  (t, m, d, j) => [0, 1, 2].forEach(q => S.chip(B.lead, t + q * d / 3, m + [0, 12, 7][q], d / 3, 0.6, { w: j % 2 ? 0.5 : 0.25, pan: 0.3 * (q - 1) })),
  (t, m, d) => chord(t, [m - 12, m - 5, m], d * 0.6, 1.05, { cut: 2600, env: 5000, decay: 14 }),
  (t, m, d, j) => send([['lead', 0.42], ['dly', 0.3], ['wet', 0.2]], (b, g) => [0, 0.5].forEach(q => S.stab(b, t + q * d, [m + (q ? 12 : 0)], d * 0.4, g, { cut: 700 + j * 700, env: 3600, decay: 14, q: 3 }))),
  (t, m, d, j) => { ding(t, m + 12, 0.45, { pan: j * 0.4 - 0.6 }); mallet(t, m, 0.3) },
  (t, m, d) => SING.keys(t, m, d, 1.2)]
const FLIPPED = FLIP + 5 * aida.TWICE
song([[AIDA, RUN[0], 6], [RUN[0], FLIP, 6], [FLIP, FLIPPED, 5], [FLIPPED, LOAD, 2], [LOAD, OK, 4], [OK, HOP, 13]], [0, 1, 2, 3, 4, 4, 5, 6, 7], c => { // 装备栏多出来的那一小节，把第五小节再唱一遍
  const i = Math.floor(c.beat) - 12, flip = i >= 0 && i < 5; slow(c, { chords: !flip || i === 4 }); if (flip) { const m = PASS[i][c.j % 4]; if (m) SKIN[i](c.t, m, c.d16, c.j % 4) } else sing(c, c.beat < 6 ? 'keys' : c.beat < 12 || c.beat >= 28 ? 'vox' : 'glass')
  if (c.left <= 1) S.tom(B.drums, c.t, 45 + 4 * (4 - c.left * 4), 0.6, 0.2) }, 0.2)
;[76, 79, 84, 88].forEach((m, i) => mallet(OK + i * 0.075, m, 0.4, { decay: 4 })); [76, 79, 83, 88].forEach((m, i) => mallet(MAIL + i * 0.06, m, 0.35, { decay: 5 })); [79, 84].forEach((m, i) => mallet(AIDA + aida.WROTE + i * 0.09, m, 0.4, { decay: 4 })) // 全部改好；发出去；写好了

// 从 Hop 到实验室，除了跳起来那几下，鼓和主旋律都不断，变的只有唱法：提醒换玻璃一样亮的，录音压低换电钢琴，记录落进列表全部打开，实验室再换回玻璃
const BELLS = remind.AT.map(t => REMIND + t), RUNG = BELLS[3] + BELLS[1] - BELLS[0], REC = MEMO + memo.REC, STOP = MEMO + memo.STOP, LIST = MEMO + memo.LAND, FAR = HOP + hop.FAR + 0.02, OVER = HOP + hop.HOP, LANDED = OVER + 0.52
const [AIR, PEN, DICE, WON] = [lab.AIR, lab.PEN, lab.DICE, lab.DICE + lab.WON / lab.FPS].map(t => LAB + t)
// 从一台跳到另一台：人在空中，音乐也屏住，落地再砸下来。拉远以后小节从头数，连跳四下正好踩在重拍上，和弦和旋律都收着，只在落地时响
song([[HOP, FAR, 11]], [0, 1, 2], c => { if (c.t < OVER - 0.02 || c.t > LANDED - 0.02) funk(c) })
song([[FAR, BELLS[0], 13]], [0, 1, 2, 3], c => { c.t > HOPS[0] - 0.1 && c.t < HOPS[3] + 0.4 ? funk({ ...c, bar: 0, next: 1 }, { stabs: 0, hook: 0 }) : funk(c, { answer: c.t > HOPS[3] ? 0.8 : 0 }); fill(c) })
song([[BELLS[0], RUNG, 16], [RUNG, LIST, 12], [LIST, WALK, 22]], [0, 1, 2, 3, 4, 5, 7, 0, 1, 2, 3, 4, 5], c => {
  const { t } = c
  if (t < RUNG - 0.01) funk(c, { by: 'glass', kick: 0.9, clap: 0.8, hats: 0.8, stabs: 0.65, open: 0.35 })
  else if (t > REC - 0.05 && t < STOP) funk(c, { by: 'keys', kick: 0.55, clap: 0, hats: 0.5, bass: 0.75, stabs: 0.3, open: 0 })
  else if (t < LAB) funk(c, { answer: t > LIST - 0.01 ? 0.6 : 0 })
  else if (t < WON) funk(c, { by: 'glass', kick: 0.9, clap: 0.7, hats: 0.75, stabs: 0.7, open: 0.4 })
  else funk(c, { answer: 0.6 })
  fill(c) })
kick(LANDED, 0.9); clap(LANDED, 1.2); S.bass(B.bass, LANDED, 41, 0.17, 1, { env: 1800 }); chord(LANDED, [65, 69, 72, 77], 0.16, 0.95, { cut: 1800, env: 5000 })
HOPS.forEach((t, i) => { const n = [0, 3, 5, 7][i]; chord(t, LOOP[0][1].map(m => m + n), 0.24, 1.15, { cut: 1900, env: 5000, decay: 9 }); mallet(t, 81 + n, 0.7, { boing: 0.12, decay: 5 }); clap(t, 0.6) }) // 跳一台，和弦整块往上搬一级
BELLS.forEach((t, i) => { const [a, b] = [[81, 88], [83, 88], [79, 86], [84, 91]][i]; ding(t, a, 0.7, { pan: -0.2 }); ding(t + 0.14, b, 0.6, { pan: 0.25 }) }); hit(LIST, LOOP[0]); [72, 76, 79, 84, 88, 91].forEach((m, i) => mallet(WON + i * 0.07, m, 0.4, { pan: i * 0.2 - 0.5 }))

// 离开桌面：鼓放下，主旋律留给电钢琴。她站起来，整首往上搬一个全音，脚步就是拍子
const STEP = 1 / 1.75, FOOT = WALK + walk.DROP + 0.1, GO = FOOT - 2 * STEP, GRAB = WALK + walk.CATCH, TR = 2
song([[WALK, GO, 7]], [6, 7], c => { const [r, ns] = LOOP[c.bar % 4]; sing(c, 'keys', 1.35); if (c.k === 0 || c.k === 8) ns.forEach((n, i) => send([['chords', 0.42], ['wet', 0.14]], (b, g) => S.keys(b, c.t + i * 0.014, n - 12 * (i > 1), c.d * 1.9, g, { pan: i * 0.3 - 0.45 }))); if (c.k % 8 === 0) S.deep(B.bass, c.t, r > 43 ? r - 12 : r, c.d * 1.7, 0.42, { drive: 1.6 }); if (c.j % 4 === 2) S.shaker(B.drums, c.t, c.t > GRAB ? 0.26 : 0.16); fill(c) })
hit(GO, up(LOOP[0], TR)); song([[GO, GO + 9 * STEP, 9], [GO + 9 * STEP, CATCH[0], 2]], [0, 1, 3], c => { funk(c, { tr: TR, answer: c.beat >= 4 ? 0.8 : 0, kick: 1.05 }); fill(c, 2) })
// 结尾：传到一个人手里一个和弦，旋律往上走一步；四只一起响两下；那句话落下来，最后一个和弦慢慢散掉
const beat = CATCH[1] - CATCH[0], FINAL = SAY + 4 * beat
CATCH.forEach((t, i) => { const [r, ns] = up(LOOP[i], TR); kick(t, 1); clap(t, i % 2 ? 1 : 0.4); S.bass(B.bass, t, r > 44 ? r - 12 : r, beat * 0.8, 1, { env: 1400 }); chord(t, ns, beat * 0.55, 1.05, { cut: 1500, env: 4600 }); SING.full(t, [78, 81, 83, 86][i] - 12, beat / 3, 1.2); for (let j = 1; j < 4; j++) { S.shaker(B.drums, t + j * beat / 4, j === 2 ? 0.3 : 0.2); if (j === 2) S.hat(B.drums, t + j * beat / 4, 0.4, { decay: 13, fc: 7800 }) } })
for (const [i, t] of [LAST + finale.ALL, LAST + finale.ALL + 0.34].entries()) { kick(t, 1); clap(t, 1); S.bass(B.bass, t, 43, 0.24, 1, { env: 1800 }); chord(t, [66, 71, 74, 78], i ? 0.5 : 0.16, 1.1, { cut: 1800, env: 5000 }) }
song([[LAST + finale.LEAVE, SAY, 1]], [0], c => S.snare(B.drums, c.t, 0.25 + 0.1 * c.j))
song([[SAY, FINAL, 4]], [0], c => { funk({ ...c, bar: Math.floor(c.beat / 2), next: 1 }, { loop: [[43, [66, 69, 71, 74]], [45, [64, 67, 71, 76]]], hook: 0, kick: c.left > 0.6 ? 1 : 0 }); const m = { 0: 78, 3: 76, 6: 71, 8: 76, 10: 78, 12: 81, 14: 79 }[c.j]; if (m) SING.full(c.t, m, c.d16, 1.1) }) // 主旋律开头那几个音，再唱一次
kick(FINAL, 1); clap(FINAL, 0.8); S.deep(B.bass, FINAL, 38, 2.6, 0.9, { decay: 1.1 }); chord(FINAL, [62, 66, 69, 73, 76], 2.2, 0.9, { cut: 700, env: 4200, decay: 2, rel: 2 }); [62, 66, 69, 73, 76, 81].forEach((n, i) => S.keys(B.chords, FINAL + i * 0.03, n, 2.4, 0.42)); [86, 90, 93].forEach((m, i) => mallet(FINAL + 0.05 + i * 0.11, m, 0.5, { decay: 2.4 }))
{ const t = FINAL + 4 * beat; [62, 69, 73, 78].forEach((n, i) => S.keys(B.chords, t + i * 0.04, n, 2.2, 0.26)); [86, 90, 93].forEach((m, i) => mallet(t + 0.05 + i * 0.16, m, 0.26, { decay: 2.6 })) } // 二维码还停在那，轻轻再应一声

// —— 音效 ——
const X = B.sfx, W = B.sfxwet, click = (t, g = 0.6, o) => S.tick(X, t, g, { f: 2500, thock: 280, ...o }), type = (ts, g = 0.3) => ts.forEach(t => S.tick(X, t, g * (0.7 + 0.5 * rnd()), { f: 1900 + 1300 * rnd(), thock: 170 + 90 * rnd(), pan: rnd() * 0.8 - 0.4 })), whoosh = (t, d, g, o) => S.whoosh(X, t, d, g, { a: 350, z: 2600, peak: 0.7, ...o }), speak = (ts, base, g = 0.2) => ts.forEach((t, i) => S.mallet(X, t, base + [0, 4, 7, 9, 7, 2][i % 6], g, { decay: 16, bright: 0.5, pan: rnd() * 0.6 - 0.3 }))
const mumble = (ts, base) => ts.forEach((t, i) => send([['sfx', 0.62], ['sfxwet', 0.08]], (b, g) => S.vox(b, t, base + [0, 3, 5, 3, 7, 5, 0, -2][(i * 5 + (i >> 2)) % 8], 0.07, g, { from: 'aeiou'[(i * 7) % 5], to: 'oaeia'[(i * 3) % 5] }))) // 手柄说话：只有腔调
const clatter = (t0, n, span, g, slow = 1.6) => { for (let i = 0; i < n; i++) { const u = rnd() ** 1.7 * span; S.tick(X, t0 + u, g * (0.25 + 0.75 * rnd()) * Math.exp(-u * slow), { f: 1500 + 3600 * rnd(), thock: 240 + 420 * rnd(), pan: rnd() * 1.6 - 0.8 }) } }, tide = t => { whoosh(t, 1.7, 0.55, { a: 250, z: 1900, peak: 0.55 }); for (let i = 0; i < 80; i++) { const u = rnd(); S.tick(X, t + 0.15 + u * 1.5, 0.34 * Math.sin(Math.PI * u) * (0.3 + 0.7 * rnd()), { f: 900 + 2600 * rnd(), thock: 160 + 380 * rnd(), pan: rnd() * 1.6 - 0.8 }) } }
const dun = (t, m, g = 1) => dive.KNOCKS.slice(0, 3).map(k => k - dive.ASK[0]).forEach((d, i) => { S.kick(X, t + d, 0.8 * g, { from: 210, to: hzOf(m), decay: 13, bend: 40, click: 0.6 }); S.stab(X, t + d, [m, m + 12, m + 19], 0.07, 0.75 * g, { cut: 900, env: 3600, decay: 20 }); S.tom(W, t + d, m, 0.4 * g) }), hzOf = m => 440 * 2 ** ((m - 69) / 12)

{ const s = []; for (let t = 0.15, gap = 0.24; t < 2.36; t += gap, gap = Math.max(0.045, gap * 0.9)) s.push(t); type(s, 0.42) }
whoosh(HIT - 0.42, 0.42, 0.7, { a: 2600, z: 260, peak: 0.93 }); S.boom(X, HIT, 1); S.boom(W, HIT, 0.5); S.snare(X, HIT, 0.5, { tone: 120, decay: 12, fc: 2400 }); clatter(HIT, 90, 1.1, 0.6)
for (const [dt, hard] of KNOCKS.slice(1)) { const g = 0.25 + hard; S.tom(X, HIT + dt, 36, g * 0.9); S.tick(X, HIT + dt, g, { f: 900, thock: 120 }); clatter(HIT + dt, Math.round(26 * g), 0.3, 0.35) }
whoosh(LENGTH[0] + 0.2, 1.1, 0.4); S.glide(X, SNAP - 0.8, [[0, 52], [0.78, 69]], 0.2); S.tick(X, SNAP, 1.3, { f: 3200, thock: 500 }); S.snare(X, SNAP, 0.9, { tone: 420, decay: 26, fc: 5200 }); S.snare(W, SNAP, 0.4, { tone: 420 }); whoosh(SNAP + 1.6, 1.4, 0.4) // 线绷紧，啪
speak(SPOKEN.flat(3).map(talk), 72, 0.26); click(L1, 0.7); click(talk(GUARD.down), 0.7); S.whoosh(X, L1, WALL - L1, 0.85, { a: 300, z: 7000, peak: 0.97, q: 2 }); S.tick(X, WALL, 0.9, { f: 1200, thock: 140 }); S.tick(X, talk(GUARD.push), 1, { f: 2600, thock: 190 }); S.whoosh(X, SENT, 0.7, 0.45, { a: 900, z: 7000, peak: 0.12 }); S.boom(X, SENT, 0.55); tide(PICK - 1.9)
for (const [k, t] of pick.TAPS) click(PICK + t, k === 'cross' ? 0.6 : 0.45, { f: k === 'cross' ? 2000 : 2900 }); click(PICK + pick.DROP, 0.7, { f: 1300, thock: 160 }); S.whoosh(X, PICK + pick.OPEN, 0.5, 0.5, { a: 3000, z: 300, peak: 0.2 })
// 入水：跳起来那口气一直往上吸，吸到头忽然没了；砸进水面，音乐被往下拖走，再从水底一点一点浮回来
S.whoosh(X, LEAP - 0.05, WATER - LEAP - 0.02, 0.85, { a: 260, z: 9000, peak: 0.97, q: 2.2 }); S.boom(X, WATER, 1.1, { from: 190, to: 32, len: 2.2 }); S.boom(W, WATER, 0.9, { from: 190, to: 32 }); S.snare(W, WATER, 0.6, { tone: 90, decay: 7, fc: 1800 }); S.whoosh(X, WATER, 1.5, 0.9, { a: 5200, z: 160, peak: 0.08, q: 1 }); S.glide(W, WATER, [[0, 88], [0.5, 40], [0.9, 31]], 0.5); S.glide(X, WATER, [[0, 88], [0.5, 40], [0.9, 31]], 0.35)
for (let i = 0; i < 54; i++) { const u = rnd() ** 1.5 * 4.2; S.bubble(i % 3 ? X : W, WATER + 0.12 + u, 260 + 900 * rnd(), 0.26 * Math.exp(-u * 0.5), rnd() * 1.6 - 0.8) } clatter(WATER, 40, 0.9, 0.4)
ASKS.forEach((t, i) => dun(t, i < 3 ? 45 : 41, i < 3 ? 0.95 : 1.15)); YES.forEach((t, i) => { click(t, 0.8, { f: i < 3 ? 2400 : 1100, thock: i < 3 ? 320 : 130 }); if (i < 3) { S.mallet(X, t + 0.02, 81 + i * 2, 0.32); S.bubble(X, t + 0.08, 500, 0.3) } else S.boom(X, t, 0.6) }); dive.CLICKS.forEach(t => click(DIVE + t, 0.4)); S.tick(X, CLEAR, 1, { f: 1000, thock: 130 })
click(AIDA + aida.CALL, 0.7); click(AIDA + aida.CALL + 0.06, 0.7); whoosh(AIDA + aida.OPEN - 0.1, 0.6, 0.35); aida.ASK.forEach(([a, b], i) => { const n = [14, 6, 7][i]; speak(Array.from({ length: n }, (_, j) => AIDA + a + (b - a) * j / n), 72, 0.18) })
S.tick(X, RUN[0] + 0.12, 1, { f: 1100, thock: 130 }); S.tick(X, RUN[0] + 0.3, 1, { f: 2400, thock: 180 }); { const o = new S.Osc(0); S.play(X, RUN[1] + 0.16, 0.7, 0.8, 0, s => Math.tanh(3 * o.sin(62)) * (0.5 + 0.5 * Math.sin(S.TAU * 24 * s)) * Math.exp(-s * 3.4)) } ;[0.1, 0.24, 0.36, 0.42].forEach(d => click(RUN[2] + d, 0.6)); for (let i = 0; i < 5; i++) S.whoosh(X, FLIP + i * aida.TWICE - 0.05, 0.26, 0.5, { a: 700, z: 5000, peak: 0.3 }); ding(RUN[4] + 0.05, 88, 0.6)
// 装备栏：六颗一颗颗落进手柄，按住 L2 + R2 一口气全冒出来，摇杆扫过去三声，松手啪地打开
LOADOUT.PUT.forEach((t, i) => { const at = LOAD + t + LOADOUT.FLY; S.mallet(X, at, [69, 72, 74, 76, 79, 81][i], 0.42, { boing: 0.1, decay: 12, pan: 0.2 }); S.tick(X, at, 0.4, { f: 1500, thock: 260 }) }); { const at = LOAD + LOADOUT.HOLD; click(at, 0.75, { f: 1300, thock: 150 }); click(at + 0.03, 0.75, { f: 1200, thock: 140 }); S.whoosh(X, at, 0.42, 0.45, { a: 300, z: 3600, peak: 0.45 }); for (let i = 0; i < 6; i++) S.bubble(i % 2 ? X : W, at + 0.09 + i * 0.045, 340 + i * 90, 0.42, i * 0.24 - 0.6) }
LOADOUT.POINT.forEach((t, i) => { click(LOAD + t, 0.7, { f: 2700 }); S.mallet(X, LOAD + t, 81 + i * 3 - (i > 1), 0.3, { decay: 14 }) }); S.bubble(X, LOAD + LOADOUT.LET, 620, 0.5); click(LOAD + LOADOUT.LET, 0.8, { f: 2000, thock: 240 }); S.whoosh(X, LOAD + LOADOUT.LET + 0.06, 0.34, 0.42, { a: 600, z: 5200, peak: 0.35 })
aida.STEP.forEach(s => { click(AIDA + s, 0.8); S.tick(X, AIDA + s, 0.6, { f: 1000, thock: 140 }) }); S.whoosh(X, MAIL, 0.8, 0.6, { a: 900, z: 7000, peak: 0.2, p0: 0, p1: 1 }); type(Array.from({ length: 18 }, (_, i) => AIDA + aida.WRITE + i * 0.062), 0.3)
hop.WORDS.forEach(w => speak(w.map(t => HOP + t), 72, 0.2)); click(HOP + hop.HOP - 0.42, 0.7); click(HOP + hop.HOP - 0.08, 0.7); S.glide(X, HOP + hop.HOP, [[0, 60], [0.3, 81], [0.5, 72]], 0.34); S.boom(X, HOP + hop.HOP + 0.52, 0.45); hop.BOUNCE.forEach((t, i) => { S.glide(X, HOP + t, [[0, 60 + i * 2], [0.24, 76 + i * 2], [0.42, 69 + i * 2]], 0.26); S.tick(X, HOPS[i], 0.8, { f: 1200, thock: 160 }) }); tide(REMIND - 1.9)
mumble(remind.VOICE.flat().map(t => REMIND + t), 57); BELLS.forEach(t => S.whoosh(X, t - 0.03, 0.4, 0.32, { a: 500, z: 3500, peak: 0.25 }))
for (const [k, t] of memo.TAPS) click(MEMO + t, 0.65, { f: k === 'cross' ? 2000 : 2800 }); speak(memo.SAID.map(t => MEMO + t), 72, 0.22); S.bell(X, REC, 84, 0.3); S.bell(X, STOP, 79, 0.3); S.whoosh(X, MEMO + memo.FORM, 0.35, 0.4, { a: 1200, z: 5000, peak: 0.4 }); S.whoosh(X, MEMO + memo.FLY - 0.05, memo.LAND - memo.FLY + 0.08, 0.6, { a: 600, z: 5200, peak: 0.92 })
whoosh(AIR + 0.3, PEN - AIR - 0.3, 0.3, { a: 700, z: 2400 }); for (let i = 0; i < lab.WON; i++) { const h = lab.HITS[i]; if (h > 0.25) S.tick(X, DICE + i / lab.FPS, 0.45 * h, { f: 1700 + 1500 * rnd(), thock: 420 + 300 * rnd(), pan: rnd() * 0.8 - 0.4 }) } S.boom(X, WON, 0.6)
type(Array.from({ length: 10 }, (_, i) => WALK + 0.45 + i * 0.085), 0.22); S.glide(X, WALK + walk.JUMP, [[0, 60], [0.2, 79], [0.36, 72]], 0.32); S.tick(X, GRAB, 0.8, { f: 1400, thock: 200 }); [60, 64, 67, 72, 76, 79, 84].forEach((m, i) => S.mallet(X, GRAB + 0.1 + i * 0.045, m + 12, 0.34, { decay: 8 })) // 脊柱一节节直起来
for (const d of [0, 0.32]) { S.bell(X, WALK + walk.BELL + d, 84, 0.5); S.kick(X, WALK + walk.BELL + d, 0.35, { from: 90, to: 60 }) } mumble(walk.TOLD.filter((_, i) => lang === 'zh' || i % 2 === 0).map(t => WALK + t), 57); S.whoosh(X, STAND - 0.05, 0.6, 0.6, { a: 400, z: 3800, peak: 0.25 }); S.tick(X, STAND, 1, { f: 900, thock: 120 }); speak(walk.SAID.map(t => WALK + t), 74, 0.24); for (let i = 0; i < 7; i++) S.shaker(X, FOOT + i * STEP, 0.4, { fc: 2300, len: 0.09, pan: i % 2 ? 0.3 : -0.3 })
CATCH.forEach((t, i) => { S.whoosh(X, t - 0.3, 0.32, 0.3, { a: 500, z: 2600, peak: 0.8, p0: i * 0.4 - 0.9, p1: i * 0.4 - 0.5 }); S.tick(X, t, 0.6, { f: 1400, thock: 200 }) }); { const o = new S.Osc(0); for (const d of [0, 0.34]) S.play(X, LAST + finale.ALL + d, 0.3, 0.6, 0, s => Math.tanh(3 * o.sin(68)) * Math.exp(-s * 9)) } S.whoosh(X, LAST + finale.LEAVE - 0.1, SAY - LAST - finale.LEAVE + 0.1, 0.5, { a: 300, z: 5000, peak: 0.95 }); S.boom(X, SAY, 0.5)
for (const [t, d] of [[AIDA - 1.3, 1.1], [HOP - 1.3, 1.1], [MEMO - 1.3, 1], [LAB - 1.3, 1], [WALK - 1.3, 1], [LAST - 1.3, 1]]) whoosh(t, d, 0.36)

// —— 混音 ——
if (SOLO) for (const k in B) if (!SOLO.includes(k)) { B[k].L.fill(0); B[k].R.fill(0) }
const duck = new Float32Array(Math.ceil(END * S.SR)).fill(1); for (const [t, g] of kicks) { const s = Math.round(t * S.SR), n = Math.round(0.24 * S.SR); for (let i = 0; i < n && s + i < duck.length; i++) if (s + i >= 0) duck[s + i] = Math.min(duck[s + i], 1 - 0.55 * Math.min(1, g) * (1 - (i / n) ** 1.5)) } const dg = s => duck[Math.min(duck.length - 1, Math.round(s * S.SR))]
const music = bus(END), echo = S.echo(B.dly, P0 * 0.75); S.mixInto(B.wet, echo, 0.7); S.mixInto(music, echo, 0.8); S.mixInto(music, B.drums, 0.9); S.mixInto(music, B.bass, s => 0.85 * dg(s)); S.mixInto(music, B.chords, s => 0.75 * dg(s)); S.mixInto(music, B.lead, 0.9); S.mixInto(music, S.reverb(B.wet, { room: 0.78 }), s => 7 * (0.5 + 0.5 * dg(s)))
// gates 是给别的声音让路的地方：起始、结束、留多少。水里：碰到水面那一刻一下子闷到底，然后花九秒慢慢开；左右也是先收窄再放宽
const deep = t => t < WATER ? 1 : clamp((t - WATER) / (CLEAR - WATER)), cut = t => t < HIT - 0.05 ? 260 + 260 * clamp(t / HIT) : t < WATER ? 20000 : 240 * (20000 / 240) ** (deep(t) ** 1.25)
const ramp = (t, a, b, to) => t > a && t < b ? 20 + to * ((t - a) / (b - a)) ** 2 : 20, dry = { L: music.L.slice(), R: music.R.slice() }
S.sweep(music, cut, t => ramp(t, SNAP - 0.9, SNAP, 300) + ramp(t, L1, WALL, 480) + ramp(t, LEAP, WATER, 760) - 32) // 平时切在 28 赫兹：电钢琴的调频会带出听不见的直流，白占响度
const gates = [[AIDA, HOP, 0.86], [BELLS[0], RUNG, 0.92], [LAB, WON, 0.9], [0, HIT - 0.12, 0.42], [WALL + 0.03, SENT - 0.02, 0.25], [WATER - 0.09, WATER - 0.005, 0], ...ASKS.map((t, i) => [t - 0.02, t + (i < 3 ? 0.5 : 0.7), 0.45])], level = t => { let g = 1; for (const [a, b, v] of gates) if (t > a && t < b) g = Math.min(g, v); if (t >= WATER && t < WATER + 0.5) g *= 0.25 + 0.75 * ((t - WATER) / 0.5); if (t >= WATER && t < CLEAR) g *= 1.35 - 0.35 * deep(t); return g }
let smooth = 1; for (let i = 0; i < music.L.length; i++) { const t = i / S.SR; smooth += (level(t) - smooth) * 0.004; const l = music.L[i] * smooth, r = music.R[i] * smooth, w = 0.25 + 0.75 * deep(t), m = (l + r) / 2, s = (l - r) / 2 * w; music.L[i] = m + s; music.R[i] = m - s }
if (!SOLO) S.drag(music, dry, WATER - 2.6, WATER, 0.9, 0.9) // 跃迁：刚才的音乐被一把往下拖走
S.mixInto(music, X, 0.84); S.mixInto(music, S.reverb(W, { room: 0.88, damp: 0.5 }), 5)
const n = music.L.length, fade = Math.round(0.9 * S.SR); for (const c of ['L', 'R']) for (let i = 0; i < fade; i++) music[c][n - 1 - i] *= i / fade
S.master(music, Number(process.env.GAIN ?? 0.57)); writeFileSync(out, S.wav(music)); console.log(lang, FILM.duration.toFixed(2), '秒；水面', WATER.toFixed(2), '全开', CLEAR.toFixed(2))
