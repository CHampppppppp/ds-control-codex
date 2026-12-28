// 扳机曲线图（移植自上游 DualSense Haptic Designer designer/triggers/TriggerPanel.tsx 的 drawTriggerProfile 与 ProfileGraph，
// 提交 e4653e82，MIT）。改动：现场位置读 live.ts（bridge 输入）；颜色和线宽从主题的画笔拿（theme/pens.ts，TASTE-212）；文字中文。
// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/pages/TriggerGraph.tsx 搬来。改动：import 路径；
// 曲线编辑（CurveEditor）照实验室：鼠标点空白加点、拖点；另加手柄 / 键盘（维护人 2026-11-24：控制点和扳机位置解耦，
// 扳机只管试手感）：✕ 抓住选中的点（像按住鼠标左键），十字键一格格挪、右摇杆拖，再按 ✕ 放下；没抓时 ← → 选点；
// △ 加点、Options 删点（引擎 `data-pad-hold` 转来的 + / Delete）；每一下都有音圈提示。现场位置线跟着拉得更深的那只扳机。

import { useEffect, useRef, useState } from 'react'
import { curveFrequency, curveValue, effectProfile, zoneFrequencies, type CurvePoint, type TriggerEffect } from './effects'
import { travelToZone, zoneToTravel } from './calibration'
import { live, reading, type Side } from './live'
import type { TriggerEvent } from '../contracts/triggers'
import { editHints } from '../workshop/parts/editKeys'
import { t } from '../i18n'
import { pens, usePenSurface, type Surface } from '../theme/pens'

export type CurveEffect = Extract<TriggerEffect, { type: 'forceCurve' | 'vibrationCurve' }>
export const isCurve = (e: TriggerEffect): e is CurveEffect =>
  e.type === 'forceCurve' || e.type === 'vibrationCurve'

const LIVE_MS = 500
/** ST-12: as tall as it is shown (the workshop's canvas gives the height); `fallback` before there is a layout. */
const tall = (c: HTMLCanvasElement | null, fallback: number) => c?.clientHeight || fallback

export function drawTriggerProfile(c: HTMLCanvasElement, H: number, eff: TriggerEffect, side: Side, zones: number[], opts: { selected?: number | null; grabbed?: boolean; surface?: Surface } = {}) {
  const PAD = 8
  const dpr = window.devicePixelRatio || 1
  const W = c.clientWidth
  if (c.width !== Math.round(W * dpr) || c.height !== Math.round(H * dpr)) {
    c.width = Math.round(W * dpr)
    c.height = Math.round(H * dpr)
  }
  // 每帧都画，所以每帧问一次画笔：换主题下一帧就跟上。力度是正在改的线（板色），振动是淡一档的字色，控制点连线是字色，选中和现场位置是光。
  const pen = pens(opts.surface)
  const px = (z: number) => PAD + (W - 2 * PAD) * zoneToTravel(z, zones)
  const py = (y: number) => H - PAD - (y / 8) * (H - 2 * PAD)
  const g = c.getContext('2d')
  if (!g) return
  g.setTransform(dpr, 0, 0, dpr, 0, 0)
  g.clearRect(0, 0, W, H)
  g.fillStyle = pen.ground
  g.fillRect(0, 0, W, H)
  g.lineWidth = pen.width.hair
  const { force, vibration } = effectProfile(eff, 200)
  const xOf = (t: number) => px(t * 10)
  g.strokeStyle = pen.grid
  for (let i = 0; i <= 10; i++) {
    const x = xOf(i / 10)
    g.beginPath()
    g.moveTo(x, PAD)
    g.lineTo(x, H - PAD)
    g.stroke()
  }
  const plot = (arr: number[], color: string, fill: string) => {
    g.beginPath()
    g.moveTo(PAD, H - PAD)
    arr.forEach((v, i) => g.lineTo(xOf(i / (arr.length - 1)), H - PAD - v * (H - 2 * PAD)))
    g.lineTo(W - PAD, H - PAD)
    g.closePath()
    g.fillStyle = fill
    g.fill()
    g.strokeStyle = color
    g.stroke()
  }
  plot(force, pen.line, pen.area)
  if (vibration.some((v) => v > 0)) {
    g.strokeStyle = pen.text2
    g.beginPath()
    vibration.forEach((v, i) => {
      const x = xOf(i / (vibration.length - 1))
      const y = H - PAD - v * (H - 2 * PAD) * (i % 2 ? 1 : 0.6)
      if (i === 0) g.moveTo(x, y)
      else g.lineTo(x, y)
    })
    g.stroke()
  }
  if (eff.type === 'vibrationCurve') {
    const freqs = zoneFrequencies(eff)
    g.fillStyle = pen.text2
    g.font = pen.font(10)
    g.textAlign = 'center'
    freqs.forEach((fz, z) => {
      if (px(z + 1) - px(z) >= 16) g.fillText(String(fz), (px(z) + px(z + 1)) / 2, PAD + 9)
    })
    g.textAlign = 'start'
  }
  if (isCurve(eff) && eff.points.length) {
    const pts = eff.points
    g.strokeStyle = pen.text
    g.lineWidth = pen.width.line
    g.beginPath()
    g.moveTo(px(0), py(pts[0].y))
    for (const p of pts) g.lineTo(px(p.x), py(p.y))
    g.lineTo(px(10), py(pts[pts.length - 1].y))
    g.stroke()
    pts.forEach((p, i) => {
      const sel = i === opts.selected
      if (sel && opts.grabbed) {
        g.beginPath()
        g.arc(px(p.x), py(p.y), pen.radius.ring, 0, Math.PI * 2)
        g.strokeStyle = pen.hot
        g.lineWidth = pen.width.bold
        g.stroke()
      }
      g.beginPath()
      g.arc(px(p.x), py(p.y), sel ? pen.radius.picked : pen.radius.point, 0, Math.PI * 2)
      g.fillStyle = sel ? pen.hot : pen.dot
      g.fill()
      g.strokeStyle = sel ? pen.onHot : pen.text
      g.lineWidth = pen.width.line
      g.stroke()
    })
    g.lineWidth = pen.width.hair
  }
  // 现场扳机位置（最近收到过输入才画）
  if (live.at && performance.now() - live.at < LIVE_MS) {
    const x = PAD + (W - 2 * PAD) * reading(side)
    g.strokeStyle = pen.hot
    g.lineWidth = pen.width.line
    g.beginPath()
    g.moveTo(x, PAD)
    g.lineTo(x, H - PAD)
    g.stroke()
    g.lineWidth = pen.width.hair
  }
  g.fillStyle = pen.text
  g.font = pen.font(10)
  g.fillText(t('trigger.graph.released.label'), PAD + 2, H - PAD - 2)
  g.textAlign = 'end'
  g.fillText(t('trigger.graph.pulled.label'), W - PAD - 2, H - PAD - 2)
  g.textAlign = 'start'
}

/** 拉得更深的那只扳机（两只放的是同一个效果）。 */
export const deeperSide = (): Side => (live.l2 >= live.r2 ? 'L2' : 'R2')

/** 只看的曲线（固件效果用）：力 / 振动随行程，叠加现场扳机位置。 */
export function ProfileGraph({ effect, zones }: { effect: TriggerEffect; zones: Record<Side, number[]> }) {
  const ref = useRef<HTMLCanvasElement>(null)
  const effRef = useRef(effect); effRef.current = effect
  const zonesRef = useRef(zones); zonesRef.current = zones
  const on = usePenSurface()
  const surface = useRef(on); surface.current = on
  useEffect(() => {
    let raf = 0
    const draw = () => {
      raf = requestAnimationFrame(draw)
      const side = deeperSide()
      if (ref.current) drawTriggerProfile(ref.current, tall(ref.current, 160), effRef.current, side, zonesRef.current[side], { surface: surface.current })
    }
    draw()
    return () => cancelAnimationFrame(raf)
  }, [])
  return <canvas ref={ref} className="graph" aria-hidden="true" />
}

const MAX_POINTS = 16
const round1 = (v: number) => Math.round(v * 10) / 10
/** 新曲线：一条水平线（两个点）。 */
export const flatCurve = (type: CurveEffect['type'] = 'forceCurve', y = 2): CurveEffect =>
  type === 'forceCurve' ? { type, points: [{ x: 0, y }, { x: 10, y }] } : { type, frequency: 40, points: [{ x: 0, y, f: 40 }, { x: 10, y, f: 40 }] }
/** 阻力 ↔ 振动：点不变（振动的点带频率）。 */
export function asType(e: CurveEffect, type: CurveEffect['type']): CurveEffect {
  if (e.type === type) return e
  return type === 'forceCurve'
    ? { type, points: e.points.map(({ x, y }) => ({ x, y })) }
    : { type, frequency: 40, points: e.points.map(({ x, y }) => ({ x, y, f: 40 })) }
}
/** 选中的点挪一下：x 夹在左右邻居之间、0–10；y 0–8。 */
export function movePoint(e: CurveEffect, i: number, dx: number, dy: number): CurveEffect {
  const pts = e.points
  const lo = i > 0 ? pts[i - 1].x : 0, hi = i < pts.length - 1 ? pts[i + 1].x : 10
  const next = [...pts]
  next[i] = { ...pts[i], x: round1(Math.min(hi, Math.max(lo, pts[i].x + dx))), y: Math.min(8, Math.max(0, Math.round((pts[i].y + dy) * 100) / 100)) }
  return { ...e, points: next } as CurveEffect
}
/** 在选中的点和它右边的点中间加一个（最后一个点就和左边的中间），高度在原来的线上。 */
export function addPoint(e: CurveEffect, i: number): { effect: CurveEffect; at: number } | null {
  const pts = e.points
  if (pts.length >= MAX_POINTS || pts.length < 1) return null
  const a = i < pts.length - 1 ? i : i - 1
  if (a < 0) return null
  const x = round1((pts[a].x + pts[a + 1].x) / 2)
  if (x <= pts[a].x || x >= pts[a + 1].x) return null
  const pt: CurvePoint = { x, y: Math.round(curveValue(pts, x) * 2) / 2 }
  if (e.type === 'vibrationCurve') pt.f = Math.round(curveFrequency(pts, x, e.frequency))
  return { effect: { ...e, points: [...pts.slice(0, a + 1), pt, ...pts.slice(a + 1)] } as CurveEffect, at: a + 1 }
}
export function removePoint(e: CurveEffect, i: number): CurveEffect | null {
  if (e.points.length <= 2) return null
  return { ...e, points: e.points.filter((_, j) => j !== i) } as CurveEffect
}

/**
 * 实验室的曲线编辑（一条折线，背后是 10 个区实际得到的强度），加上手柄：
 * ← → 选点、↑ ↓ 调强度（0.5 级）；✕ 抓住，← → 挪位置（0.1 区）、右摇杆拖，再 ✕ 放下、○ 还原；△ 加点；Options 删点；○ 放下曲线。和音圈的编辑键一样（workshop/parts/editKeys.ts）。
 */
export function CurveEditor({ effect, onChange, selected, onSelect, zones, cue }: {
  effect: CurveEffect; onChange: (e: CurveEffect) => void; selected: number; onSelect: (i: number) => void
  zones: Record<Side, number[]>; cue: (event: TriggerEvent) => void
}) {
  const ref = useRef<HTMLCanvasElement>(null)
  const effRef = useRef(effect); effRef.current = effect
  const zonesRef = useRef(zones); zonesRef.current = zones
  const [grabbed, setGrabbed] = useState(false)
  const grabFrom = useRef<CurveEffect | null>(null)
  const surface = usePenSurface()
  const view = useRef({ selected, grabbed, surface }); view.current = { selected, grabbed, surface }
  const drag = useRef<number | null>(null)
  const points = effect.points
  const sel = Math.min(selected, points.length - 1)

  useEffect(() => {
    let raf = 0
    const draw = () => {
      raf = requestAnimationFrame(draw)
      const side = deeperSide()
      if (ref.current) drawTriggerProfile(ref.current, tall(ref.current, 260), effRef.current, side, zonesRef.current[side], view.current)
    }
    draw()
    return () => cancelAnimationFrame(raf)
  }, [])

  const PAD = 8
  const geo = () => {
    const W = ref.current?.clientWidth ?? 0, H = tall(ref.current, 260)
    const z = zonesRef.current[deeperSide()]
    return {
      W,
      px: (x: number) => PAD + (W - 2 * PAD) * zoneToTravel(x, z),
      py: (y: number) => H - PAD - (y / 8) * (H - 2 * PAD),
      zoneAt: (x: number) => travelToZone(Math.min(1, Math.max(0, (x - PAD) / Math.max(1, W - 2 * PAD))), z),
      strengthAt: (y: number) => Math.min(8, Math.max(0, ((H - PAD - y) / (H - 2 * PAD)) * 8)),
    }
  }
  const nudge = (dx: number, dy: number) => {
    const next = movePoint(effect, sel, dx, dy)
    const p = next.points[sel], q = points[sel]
    if (p.x === q.x && p.y === q.y) { cue('edge'); return }
    onChange(next); cue('nudge')
  }
  const onKeyDown = (e: React.KeyboardEvent) => {
    const k = e.key
    if (k === 'Enter') { e.preventDefault(); grabFrom.current = grabbed ? null : effect; setGrabbed(!grabbed); cue(grabbed ? 'drop' : 'grab'); return }
    if (k === 'Escape') {   // 抓住时 ○ 还原到抓之前；没抓时交给引擎放下曲线
      if (!grabbed) return
      e.preventDefault()
      if (grabFrom.current) onChange(grabFrom.current)
      grabFrom.current = null; setGrabbed(false); cue('drop'); return
    }
    if (k === '+' || k === '=') {
      e.preventDefault()
      const added = addPoint(effect, sel)
      if (!added) { cue('edge'); return }
      onChange(added.effect); onSelect(added.at); cue('point'); return
    }
    if (k === 'Delete' || k === 'Backspace') {
      e.preventDefault()
      const next = removePoint(effect, sel)
      if (!next) { cue('edge'); return }
      setGrabbed(false); onChange(next); onSelect(Math.max(0, sel - 1)); cue('point'); return
    }
    const step = { ArrowLeft: -1, ArrowRight: 1 }[k], lift = { ArrowUp: 1, ArrowDown: -1 }[k]
    if (!step && !lift) return
    e.preventDefault()
    if (grabbed || lift) { nudge((step ?? 0) * 0.1, (lift ?? 0) * 0.5); return }   // ↑ ↓ 随时调强度；抓住时 ← → 挪位置
    const next = sel + (step ?? 0)
    if (next < 0 || next >= points.length) { cue('edge'); return }
    onSelect(next); cue('pick')
  }
  // 右摇杆：抓住时拖点（像素换成区和强度）；没抓时让页面照常滚。
  useEffect(() => {
    const c = ref.current
    if (!c) return
    const onDrag = (event: Event) => {
      if (!view.current.grabbed) return
      event.preventDefault()
      const { dx, dy } = (event as CustomEvent<{ dx: number; dy: number }>).detail
      const W = Math.max(1, (c.clientWidth || 300) - 2 * PAD), H = tall(c, 260)
      const e = effRef.current
      const i = Math.min(view.current.selected, e.points.length - 1)
      const next = movePoint(e, i, (dx / W) * 10, (-dy / (H - 2 * PAD)) * 8)
      if (next.points[i].x !== e.points[i].x || next.points[i].y !== e.points[i].y) onChange(next)
    }
    c.addEventListener('padscroll', onDrag)
    return () => c.removeEventListener('padscroll', onDrag)
  }, [onChange])

  // 鼠标：照实验室，点中点就拖，点空白加点再拖。
  const local = (e: React.PointerEvent) => {
    const r = ref.current!.getBoundingClientRect()
    return { x: e.clientX - r.left, y: e.clientY - r.top }
  }
  const onDown = (e: React.PointerEvent) => {
    if (e.button !== 0) return
    const { x, y } = local(e)
    const { px, py, zoneAt, strengthAt } = geo()
    let hit = -1, best = 10
    points.forEach((p, i) => { const d = Math.hypot(px(p.x) - x, py(p.y) - y); if (d <= best) { best = d; hit = i } })
    if (hit < 0) {
      if (points.length >= MAX_POINTS) { cue('edge'); return }
      const z = round1(zoneAt(x))
      hit = points.findIndex((p) => p.x > z)
      if (hit < 0) hit = points.length
      const pt: CurvePoint = { x: z, y: strengthAt(y) }
      if (effect.type === 'vibrationCurve') pt.f = Math.round(curveFrequency(points, z, effect.frequency))
      onChange({ ...effect, points: [...points.slice(0, hit), pt, ...points.slice(hit)] } as CurveEffect)
      cue('point')
    }
    onSelect(hit)
    drag.current = hit
    ref.current!.setPointerCapture?.(e.pointerId)
    ref.current!.focus()
  }
  const onMove = (e: React.PointerEvent) => {
    const i = drag.current
    if (i === null) return
    const { x, y } = local(e)
    const { zoneAt, strengthAt } = geo()
    const pts = effRef.current.points
    const target = { x: round1(zoneAt(x)), y: strengthAt(y) }
    onChange(movePoint(effRef.current, i, target.x - pts[i].x, target.y - pts[i].y))
  }

  const p = points[sel]
  const hold = grabbed ? editHints.grab(t('trigger.keys.move.hint'), t('trigger.keys.strength.hint'), ',') : editHints.edit(t('trigger.keys.strength.hint'), ',')
  return (
    <canvas ref={ref} className="graph trigger-curve" tabIndex={0} role="group" data-pad-hold={hold} data-grabbed={grabbed || undefined}
      aria-label={t(grabbed ? 'trigger.curve.grabbed.status' : 'trigger.curve.status', { kind: t.of('trigger.kind', `${effect.type}.name`), index: sel + 1, count: points.length, travel: Math.round(zoneToTravel(p.x, zones[deeperSide()]) * 100), strength: p.y.toFixed(1) })}
      onKeyDown={onKeyDown} onPointerDown={onDown} onPointerMove={onMove}
      onPointerUp={() => (drag.current = null)} onPointerCancel={() => (drag.current = null)}
      onBlur={() => { if (grabbed) setGrabbed(false) }} />
  )
}
