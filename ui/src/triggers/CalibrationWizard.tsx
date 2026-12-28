// 扳机行程校准：墙测（移植自上游 DualSense Haptic Designer designer/triggers/CalibrationWizard.tsx，提交 e4653e82，MIT）。
// 两个扳机在某个隐藏的区放一道强阻力墙；慢慢按到碰墙并停住，读数稳定就记一次。每道墙记 3 次后完全松开，墙换位置。
// 1–9 区打乱轮流，想停就停，再用所有记录拟合一条直线，得到每个区的实际起点。
// 改动：读数来自 bridge 的输入帧（约 60 Hz，上游是每个输入报告）；结束时恢复页面上的两个效果；文字中文。
// 判稳的常量与上游相同。
// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/pages/CalibrationWizard.tsx 搬来。改动：墙经
// `triggerAudition` 发（USB、蓝牙都行）；读数来自 live.ts（`liveInput`）；结果经 `triggerCalibration` 存进 local.json；
// 记下一次、墙换位置、拟合完成各有音圈提示；按钮换 PADUI；在弹窗里（扳机只给墙，快拉不翻页）。判定逻辑一字未改。

import { useEffect, useRef, useState } from 'react'
import type { BridgeClient } from '../bridge'
import type { TriggerEvent } from '../contracts/triggers'
import { Button, Hint, Inline, Notice } from '../blocks'
import { DEFAULT_ZONES, fitLine, getCalibration, onCalibration, setCalibration, toLocal, zonesFromFit, type LineFit, type WallHold } from './calibration'
import { audition, live, onLive, trigger, type Side } from './live'
import { currentLanguage, t } from '../i18n'
import { usePens } from '../theme/pens'

export const STRENGTH = 8
export const HOLDS_PER_WALL = 3
export const MIN_ZONES_PER_SIDE = 4
export const PRESSED = 2.5 / 255
export const RELEASED = 1.5 / 255
export const CLIPPED = 0.99
export const STEADY_MS = 700
export const STEADY_RANGE = 0.012

const setWall = (client: BridgeClient, zone: number) => {
  const wall = { type: 'feedback' as const, position: zone, strength: STRENGTH }
  void audition(client, { L2: wall, R2: wall })
}
const shuffled = () => {
  const z = [1, 2, 3, 4, 5, 6, 7, 8, 9]
  for (let i = z.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[z[i], z[j]] = [z[j], z[i]]
  }
  return z
}
const pct = (v: number) => (Number.isFinite(v) ? `${(v * 100).toFixed(1)}%` : '–')
const byte = (v: number) => (Number.isFinite(v) ? String(Math.round(v * 255)) : '–')
export const median = (v: number[]) => {
  if (!v.length) return NaN
  const s = [...v].sort((a, b) => a - b)
  const m = s.length >> 1
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2
}

export function useTriggerCalibration() {
  const [cal, setCal] = useState(getCalibration)
  useEffect(() => {
    const off = onCalibration(() => setCal(getCalibration()))
    return () => void off()
  }, [])
  return cal
}

/** 墙测的判定（纯逻辑，便于测试）：每来一个读数调一次 step，返回本次记下的一个 hold 或 null。 */
export interface Run {
  queue: number[]
  zone: number
  count: number
  phase: 'ready' | 'recorded'
  window: { t: number; a: number; side: Side }[]
  side: Side | null
  wobble: number
}

export function newRun(queue = shuffled()): Run {
  const q = [...queue]
  return { queue: q, zone: q.shift()!, count: 0, phase: 'ready', window: [], side: null, wobble: 0 }
}

/** 推进一步。返回 { hold, moved }：hold 是新记下的读数；moved 为 true 表示墙换到了 r.zone。 */
export function step(r: Run, t: number, l2: number, r2: number, refill: () => number[] = shuffled): { hold: WallHold | null; moved: boolean } {
  const side: Side = l2 >= r2 ? 'L2' : 'R2'
  const a = side === 'L2' ? l2 : r2
  if (r.phase === 'recorded') {
    if (Math.max(l2, r2) <= RELEASED) {
      r.phase = 'ready'
      r.window = []
      if (r.count >= HOLDS_PER_WALL) {
        if (!r.queue.length) r.queue = refill()
        r.zone = r.queue.shift()!
        r.count = 0
        return { hold: null, moved: true }
      }
    }
    return { hold: null, moved: false }
  }
  if (a < PRESSED) {
    r.window = []
    r.side = null
    return { hold: null, moved: false }
  }
  r.window.push({ t, a, side })
  while (r.window.length && t - r.window[0].t > STEADY_MS) r.window.shift()
  const span = r.window.length ? t - r.window[0].t : 0
  const vals = r.window.map((w) => w.a)
  r.side = side
  r.wobble = (Math.max(...vals) - Math.min(...vals)) * 255
  const steady = span >= STEADY_MS * 0.9 && Math.max(...vals) - Math.min(...vals) <= STEADY_RANGE && r.window.every((w) => w.side === side)
  if (!steady) return { hold: null, moved: false }
  const hold = { zone: r.zone, side, value: median(vals) }
  r.count++
  r.phase = 'recorded'
  r.window = []
  return { hold, moved: false }
}

/** 由记录得到要保存的校准：全部记录一条线；某个扳机记录覆盖 ≥ 4 个区时它另有自己的线。 */
export function calibrationFrom(holds: WallHold[], measuredAt: string) {
  const fitHolds = holds.filter((h) => h.value < CLIPPED)
  const fitAll = fitLine(fitHolds)
  if (!fitAll) return null
  const own = (side: Side) => {
    const mine = fitHolds.filter((h) => h.side === side)
    const fit = fitLine(mine)
    return fit && new Set(mine.map((h) => h.zone)).size >= MIN_ZONES_PER_SIDE ? { fit, zones: zonesFromFit(fit) } : undefined
  }
  return { zones: zonesFromFit(fitAll), fit: fitAll, sides: { L2: own('L2'), R2: own('R2') }, holds, measuredAt }
}

/** `restore`：关掉墙后扳机回到什么（试扳机开着时是两个编辑器的效果，否则停掉）。 */
export function CalibrationWizard({ client, hid, restore, cue, onClose }: { client: BridgeClient; hid: boolean; restore: () => void; cue: (event: TriggerEvent) => void; onClose: () => void }) {
  const [, setTick] = useState(0)
  useEffect(() => {
    const id = window.setInterval(() => setTick((t) => t + 1), 50)
    return () => window.clearInterval(id)
  }, [])
  const saved = useTriggerCalibration()
  const [running, setRunning] = useState(false)
  // 长测试可以接着做：上次存下的记录还在 local.json 里（toLocal 留最近 400 次）。
  const [holds, setHolds] = useState<WallHold[]>(() => saved?.holds ?? [])
  const [msg, setMsg] = useState('')
  const run = useRef<Run | null>(null)
  const restoreRef = useRef(restore)
  restoreRef.current = restore
  const restoreEffects = () => restoreRef.current()
  const cueRef = useRef(cue)
  cueRef.current = cue

  useEffect(() => () => {
    run.current = null
    restoreEffects()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    if (!running) return
    return onLive(() => {
      if (!run.current) return
      const { hold, moved } = step(run.current, performance.now(), live.l2, live.r2)
      if (hold) { setHolds((h) => [...h, hold]); cueRef.current('wall-hold') }
      if (moved) { setWall(client, run.current.zone); cueRef.current('wall-move') }
    })
  }, [running, client])

  const start = () => {
    run.current = newRun()
    setWall(client, run.current.zone)
    setRunning(true)
    setMsg('')
  }
  const stop = () => {
    run.current = null
    setRunning(false)
    restoreEffects()
  }

  const fitHolds = holds.filter((h) => h.value < CLIPPED)
  const clipped = holds.length - fitHolds.length
  const fitAll = fitLine(fitHolds)
  const fitL = fitLine(fitHolds.filter((h) => h.side === 'L2'))
  const fitR = fitLine(fitHolds.filter((h) => h.side === 'R2'))

  const save = () => {
    const cal = calibrationFrom(holds, new Date().toISOString())
    if (!cal) return
    setCalibration(cal)
    cueRef.current('calibrated')
    void trigger(client, 'triggerCalibration', { action: 'set', value: toLocal(cal) }).catch((e) => setMsg(t('trigger.calibrate.saveFailed.error', { reason: e instanceof Error ? e.message : String(e) })))
    const which = (['L2', 'R2'] as Side[]).filter((sd) => cal.sides[sd])
    setMsg(
      which.length === 2
        ? t('trigger.calibrate.saved.both.status')
        : which.length ? t('trigger.calibrate.saved.one.status', { side: which[0], count: MIN_ZONES_PER_SIDE }) : t('trigger.calibrate.saved.shared.status', { count: MIN_ZONES_PER_SIDE }),
    )
  }

  const r = run.current
  const reading = Math.max(live.l2, live.r2)
  const prompt = !r
    ? ''
    : r.phase === 'recorded'
      ? r.count >= HOLDS_PER_WALL
        ? t('trigger.calibrate.wallDone.status')
        : t('trigger.calibrate.recorded.status', { count: r.count, total: HOLDS_PER_WALL })
      : t('trigger.calibrate.press.status', { count: r.count, total: HOLDS_PER_WALL })

  return (
    <section className="trigger-calibration">
      {!hid && <Notice tone="error">{t('trigger.calibrate.disconnected.error')}</Notice>}
      <Hint>{t('trigger.calibrate.intro.hint', { count: HOLDS_PER_WALL })}</Hint>
      <Inline>
        {running ? <Button onClick={stop}>{t('action.stop.action')}</Button> : <Button kind="primary" disabled={!hid} onClick={start}>{holds.length ? t('action.continue.action') : t('action.start.action')}</Button>}
        <Button disabled={running || !holds.length} onClick={() => setHolds([])}>{t('trigger.calibrate.clear.action')}</Button>
        <span className="mono">{t('trigger.calibrate.live.status', { l2: byte(live.l2), r2: byte(live.r2), count: holds.length, left: holds.filter((h) => h.side === 'L2').length })}</span>
      </Inline>
      <div className="trigger-meter"><div style={{ width: `${reading * 100}%`, background: r?.phase === 'recorded' ? 'var(--accent)' : 'var(--success)' }} /></div>
      {prompt && <div>{prompt}</div>}
      {r?.phase === 'ready' && r.side && (
        <div className="mono">{t('trigger.calibrate.reading.status', { side: r.side, wobble: r.wobble.toFixed(0), limit: Math.round(STEADY_RANGE * 255), seconds: STEADY_MS / 1000 })}</div>
      )}
      {holds.length > 0 && !running && (
        <>
          <Scatter holds={holds} fits={{ L2: fitL, R2: fitR }} />
          <FitSummary label={t('trigger.calibrate.both.label')} fit={fitAll} />
          <FitSummary label="L2" fit={fitL} />
          <FitSummary label="R2" fit={fitR} />
          {clipped > 0 && <Hint>{t('trigger.calibrate.clipped.hint', { count: clipped })}</Hint>}
          <ZoneTable holds={holds} />
        </>
      )}
      {msg && <div>{msg}</div>}
      <Inline>
        <Button kind="primary" disabled={!fitAll || running} onClick={save}>{t('trigger.calibrate.use.action')}</Button>
        <Button disabled={!saved || running} onClick={() => {
          setCalibration(null)
          void trigger(client, 'triggerCalibration', { action: 'clear' }).catch(() => undefined)
        }}>{t('trigger.calibrate.reset.action')}</Button>
        <Hint>{saved ? t('trigger.calibrate.done.status', { time: new Date(saved.measuredAt).toLocaleString(currentLanguage()) }) : t('trigger.calibrate.none.status')}</Hint>
      </Inline>
      <Inline><Button onClick={() => { stop(); onClose() }}>{t('action.close.action')}</Button></Inline>
    </section>
  )
}

function FitSummary({ label, fit }: { label: string; fit: LineFit | null }) {
  if (!fit) return null
  return (
    <div className="mono">
      {t('trigger.calibrate.fit.status', { label, intercept: pct(fit.intercept), slope: pct(fit.slope), byteIntercept: byte(fit.intercept), byteSlope: (fit.slope * 255).toFixed(1), rms: pct(fit.rms), count: fit.n })}
    </div>
  )
}

function ZoneTable({ holds }: { holds: WallHold[] }) {
  return (
    <table className="mono">
      <thead>
        <tr>{['zone', 'default', 'l2', 'r2', 'both', 'byte', 'count'].map((column) => <th key={column}>{t.of('trigger.calibrate.column', `${column}.label`)}</th>)}</tr>
      </thead>
      <tbody>
        {DEFAULT_ZONES.map((d, z) => {
          const at = holds.filter((h) => h.zone === z)
          if (!at.length) return null
          const all = median(at.map((h) => h.value))
          return (
            <tr key={z}>
              <td>{z}</td>
              <td>{pct(d)}</td>
              <td>{pct(median(at.filter((h) => h.side === 'L2').map((h) => h.value)))}</td>
              <td>{pct(median(at.filter((h) => h.side === 'R2').map((h) => h.value)))}</td>
              <td>{pct(all)}</td>
              <td>{byte(all)}</td>
              <td>{at.length}</td>
            </tr>
          )
        })}
      </tbody>
    </table>
  )
}

function Scatter({ holds, fits }: { holds: WallHold[]; fits: Record<Side, LineFit | null> }) {
  const W = 420
  const H = 220
  const p = 28
  const x = (z: number) => p + ((W - 2 * p) * z) / 10
  const y = (v: number) => H - p - (H - 2 * p) * v
  // 画笔（theme/pens.ts）：L2 用板色那条线，R2 用第二条线；网格、虚线和刻度也从画笔拿，换主题跟着变。
  const pen = usePens()
  const SIDE_COLOR: Record<Side, string> = { L2: pen.line, R2: pen.second }
  return (
    <svg width={W} height={H} className="scatter">
      <rect width={W} height={H} fill={pen.ground} />
      {[0, 0.25, 0.5, 0.75, 1].map((v) => (
        <g key={v}>
          <line x1={p} x2={W - p} y1={y(v)} y2={y(v)} stroke={pen.grid} />
          <text x={2} y={y(v) + 3} fontSize={9} fill={pen.text2}>{v * 100}%</text>
        </g>
      ))}
      {DEFAULT_ZONES.map((_, z) => <text key={z} x={x(z) - 3} y={H - 10} fontSize={9} fill={pen.text2}>{z}</text>)}
      <line x1={x(0)} y1={y(0)} x2={x(10)} y2={y(1)} stroke={pen.guide} strokeDasharray="4 3" />
      {(['L2', 'R2'] as Side[]).map((sd) => {
        const f = fits[sd]
        return f && <line key={sd} x1={x(0)} y1={y(f.intercept)} x2={x(10)} y2={y(f.intercept + f.slope * 10)} stroke={SIDE_COLOR[sd]} strokeWidth={pen.width.line} />
      })}
      {holds.map((h, i) => <circle key={i} cx={x(h.zone) + (h.side === 'L2' ? -3 : 3)} cy={y(h.value)} r={2.5} fill={SIDE_COLOR[h.side]} />)}
      <text x={W - p - 60} y={14} fontSize={9} fill={SIDE_COLOR.L2}>● L2</text>
      <text x={W - p - 30} y={14} fontSize={9} fill={SIDE_COLOR.R2}>● R2</text>
    </svg>
  )
}
