// REC-LEVEL (issues B2 + F1): the one level / waveform / timeline block. Everything that records or plays sound shows
// it the same way — 随手记's panel while it records, a note's playback, and Workshop's 语音剪辑 (提醒的语音 are made there).
// The sound itself stays native; this only draws the peaks it is handed.
// FIX-1208 (维护人: 「学 Voice Memos」): one red line is always "now" —
//
//   live     recording: the bars run from right to left past a red line that stays put (now); a ruler of seconds runs
//            with them above; a head row with the red dot, an optional heading and the clock counting up
//   kept     the same card once the recording is over (随手记's playback, panel and notes tab): the same running bars and
//            red line, moved by the player; `overview` adds the whole length as one thin line under them
//   line     playback in a row: the whole clip laid out, the played part bright, the rest quiet, a red playhead with
//            a knob at each end sweeping over it; click or drag anywhere to go there
//   track    the editor's big waveform (Workshop): per-pixel peaks, speech bright, pieces in alternating bands,
//            what lies past `limit` under 警, the same red playhead; the page lays its selection over it (`children`)
//
// No ground of its own: the strip shows the surface it sits on and draws in that surface's words colour (CSS `color`:
// 字 on paper, 板上字 on the slab, 光上字 with `tone="acid"`, a piece of 光); the red line is the theme's 警. No colour is
// written here, and a theme change repaints it (`usePens` re-renders on one). `SoundRuler` is the time axis above a track.
import { useEffect, useRef, type ReactNode } from 'react'
import { Pause, Play } from 'lucide-react'
import { IconButton } from './buttons'
import { usePens } from '../theme/pens'
import { t } from '../i18n'
import './soundStrip.css'

const stopWhat = { memo: 'sound.stop.recording.name', workshop: 'sound.stop.recording.name', dictation: 'sound.stop.dictation.name', transcribe: 'sound.stop.transcribe.name' } as const
const stopWhy = { deviceLost: 'sound.stop.deviceLost.hint', permission: 'sound.stop.permission.hint', error: 'sound.stop.error.hint', timeout: 'sound.stop.timeout.hint', controllerLost: 'sound.stop.controllerLost.hint' } as const
/** F1: the one short line for a recording or recognition that stopped on its own (the App's `RecordingStops.line`). */
export function soundStopLine(kind: keyof typeof stopWhat, reason: keyof typeof stopWhy): string {
  return t('sound.stop.line.error', { what: t(stopWhat[kind] ?? stopWhat.memo), why: t(stopWhy[reason] ?? stopWhy.error) })
}

/** mm:ss.cc — `short` drops the hundredths. */
export function soundTime(value: number, short = false): string {
  const ticks = Math.round(Math.max(0, value) * 100)
  const text = `${String(Math.floor(ticks / 6000)).padStart(2, '0')}:${String(Math.floor(ticks / 100) % 60).padStart(2, '0')}`
  return short ? text : `${text}.${String(ticks % 100).padStart(2, '0')}`
}

export interface SoundStripProps {
  /** What it is, for a screen reader and the seek slider. */
  label: string
  /** Peak per cell, 0–1, from the start. */
  peaks: ArrayLike<number>
  /** Seconds one cell covers (10 ms, the summary the App sends). */
  cell?: number
  /** The length: the recording so far, or the clip. Defaults to the cells' length. */
  seconds?: number
  size?: 'line' | 'track'
  /** Recording: scrolls, newest at the right; the dot and the clock show it runs. */
  live?: boolean
  /** Seconds visible while live. */
  window?: number
  /** The playhead. */
  position?: number
  /** Makes it a seek slider (click, drag, or ← → on the controller by `step`). */
  onSeek?: (at: number) => void
  step?: number
  /** Past this many seconds the strip is under 警 (a voice's length limit). */
  limit?: number
  /** Per cell: speech. Cells outside it draw quiet (Workshop's 「只留说话」). */
  loud?: ArrayLike<boolean>
  /** Seconds where one piece meets the next: a hairline, and every other piece on a band. */
  cuts?: number[]
  /** The clock beside the strip (`live` and `line`). */
  clock?: boolean
  /** Above a live (or kept) strip, beside the dot (随手记's panel: when the note was started). */
  heading?: string
  /** `acid`: on a piece of 光, the theme's highlight (随手记's panel while it records). */
  tone?: 'plain' | 'acid'
  /** MP-01 (design.md §3.16.1, 维护人 12-10「就喜欢之前那一版」): the live card kept once the recording is over — the same
   *  head row, ruler, bars and red "now" line where it stood, stopped. `position` is "now" (the end when not given): bars
   *  after it draw quiet, playing moves them past the line. A click on the bars, or ← → on the controller, seeks. */
  kept?: boolean
  /** With `kept`: a play / pause button where the recording dot was; `playing` says which. No fast-forward, no speed. */
  onPlay?: () => void
  playing?: boolean
  /** With `kept`: how fast it plays (1 is as recorded). The bars run at this speed between two reports of `position`. */
  speed?: number
  /** With `kept`: a thin line of the whole length under the bars; click or drag on it goes anywhere in the recording. */
  overview?: boolean
  disabled?: boolean
  className?: string
  children?: ReactNode
}

const bar = 3, gap = 2
/** Where "now" stands while recording, as a share of the width: the bars come from there and run left. */
export const NOW_AT = 0.8
/** Seconds a live strip runs on past the last cells it was handed (the App sends every 0.1 s). */
const LEAD = 0.15
/** Kept: seconds the bars run on past the last reported position, so a player that stalled stops them. */
const COAST = 1
/** Kept: further off than this is a jump (a seek, another note), not a report to catch up with. */
const JUMP = 0.3
/** Kept: the height of the `overview` line's place under the bars. */
const OVERVIEW = 16

export function SoundStrip({ label, peaks, cell = 0.01, seconds, size = 'line', live, window: shown = 8, position, onSeek, step = 1, limit, loud, cuts, clock = size === 'line' || !!live, heading, tone = 'plain', kept, onPlay, playing, speed = 1, overview, disabled, className, children }: SoundStripProps) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const pen = usePens()   // only so a theme change repaints: the colours are read off the element (`inks`)
  const total = seconds ?? peaks.length * cell
  const playhead = size === 'line' && !live && !kept ? position : undefined
  // Kept: drawn as live, "now" at the playhead (the end until it plays), with the rest of the recording after it.
  const now = kept ? Math.max(0, Math.min(total, position ?? total)) : total
  const drawing = useRef<Drawing>({ peaks, cell, total, live, shown, position: playhead, limit, loud, cuts, size })
  drawing.current = kept ? { peaks, cell, total: now, data: total, after: true, live: true, shown, size, overview } : { peaks, cell, total, live, shown, position: playhead, limit, loud, cuts, size }
  // FIX-1208 (维护人: 「条子的动画太卡、很钝」): the App hands new cells ten times a second, so the bars jumped 4–5 px at
  // 10 fps. While live, every frame moves "now" on by the time since the last hand-over (at most one more hand-over's
  // worth, so a stalled feed stops instead of running away); new cells join as they come.
  const clockNow = () => typeof performance === 'undefined' ? 0 : performance.now()
  const arrived = useRef<{ total: number; at: number } | null>(null)
  if (arrived.current?.total !== total) arrived.current = { total, at: clockNow() }
  // Kept: the player says where it is about four times a second, and its reports come a little early or late. The bars
  // run at the playing speed on every frame, as they do while recording, and lean towards each report instead of
  // jumping to it; `head` is where they are drawn, `report` the last thing the player said.
  const head = useRef(now), report = useRef<{ now: number; playing: boolean; speed: number; at: number } | null>(null), seen = useRef<number | null>(null)
  const runs = !!kept && !!playing
  if (report.current?.now !== now || report.current.playing !== runs || report.current.speed !== speed) report.current = { now, playing: runs, speed, at: clockNow() }
  useEffect(() => {
    if (kept && Math.abs(head.current - now) > JUMP + (runs ? COAST * speed : 0)) head.current = now
    const paint = () => draw(canvas.current, kept ? { ...drawing.current, total: Math.min(total, head.current) } : drawing.current)
    paint()
    let frame = 0
    if (kept && (runs || head.current !== now) && typeof requestAnimationFrame !== 'undefined') {
      const tick = (time: number) => {
        const passed = Math.max(0, time - (seen.current ?? time)) / 1000, said = report.current!
        seen.current = time
        const target = Math.min(total, said.now + (runs ? Math.min(COAST, Math.max(0, time - said.at) / 1000) * speed : 0))
        const next = head.current + (runs ? passed * speed : 0), off = target - next
        head.current = Math.abs(off) > JUMP || (!runs && Math.abs(off) < 0.002) ? target : next + off * (1 - Math.exp(-passed / JUMP))
        paint()
        if (runs || head.current !== target) frame = requestAnimationFrame(tick); else seen.current = null
      }
      frame = requestAnimationFrame(tick)
    } else seen.current = null
    if (live && typeof requestAnimationFrame !== 'undefined') {
      const tick = (time: number) => {
        const ahead = Math.min(LEAD, Math.max(0, (time - (arrived.current?.at ?? time)) / 1000))
        draw(canvas.current, { ...drawing.current, total: drawing.current.total + ahead, data: drawing.current.total })
        frame = requestAnimationFrame(tick)
      }
      frame = requestAnimationFrame(tick)
    }
    const observer = typeof ResizeObserver === 'undefined' || !canvas.current ? null : new ResizeObserver(paint)
    if (observer && canvas.current) observer.observe(canvas.current)
    return () => { observer?.disconnect(); if (frame) cancelAnimationFrame(frame) }
  }, [pen, tone, peaks, peaks.length, cell, total, live, kept, now, runs, speed, overview, shown, playhead, limit, loud, cuts, size])
  const seekAt = (event: React.PointerEvent<HTMLElement>) => {
    const box = event.currentTarget.getBoundingClientRect()
    if (box.width <= 0 || !onSeek || disabled) return
    // Kept: the bars stand at their own moments around the red line (`shown` seconds up to it), as they are drawn.
    const at = kept && !(overview && event.clientY > box.bottom - OVERVIEW) ? Math.min(total, head.current) + (event.clientX - box.left - box.width * NOW_AT) / (box.width * NOW_AT / shown) : (event.clientX - box.left) / box.width * total
    onSeek(Math.max(0, Math.min(total, at)))
  }
  const at = kept ? now : Math.max(0, Math.min(total, position ?? 0))
  // A kept strip in a row of its own controls (no heading) has its clock beside it, as `line` does, and its play button before it; always both
  // times so the bars keep their width.
  const beside = kept && !heading
  const time = live ? soundTime(total, true) : kept ? (beside || now < total ? `${soundTime(now, true)} / ${soundTime(total, true)}` : soundTime(total, true))
    : position !== undefined ? `${soundTime(at, true)} / ${soundTime(total, true)}` : soundTime(total, true)
  const seeking = !!onSeek && size === 'line' && !live
  const wave = <span className="b-sound-wave" onPointerDown={seeking ? seekAt : undefined}
    onPointerMove={seeking && kept && overview ? event => { if (event.buttons & 1 && event.clientY > event.currentTarget.getBoundingClientRect().bottom - OVERVIEW) seekAt(event) } : undefined}>
    <canvas ref={canvas} aria-hidden="true" />
    {seeking && <input type="range" className="b-sound-seek" data-pad-cover="" aria-label={label} disabled={disabled} min={0} max={total || 0} step="any" data-pad-step={step}
      value={at} aria-valuetext={t('sound.position.status', { time: soundTime(at, true), total: soundTime(total, true) })}
      data-kept={kept || undefined} onChange={event => onSeek(Number(event.currentTarget.value))} />}
    {size === 'track' && position !== undefined && total > 0 && <span className="b-sound-playhead" style={{ left: `${at / total * 100}%` }} />}
    {children}
  </span>
  const headed = live || (kept && !beside)
  const play = kept && onPlay && <IconButton round className="b-sound-play" label={playing ? t('player.pause.action') : t('player.play.action')} disabled={disabled}
    icon={playing ? <Pause aria-hidden="true" /> : <Play aria-hidden="true" />} onClick={onPlay} />
  return <span className={['b-sound', className].filter(Boolean).join(' ')} data-size={size} data-live={live ? '' : kept ? 'kept' : undefined} data-tone={tone === 'acid' ? tone : undefined} data-beside={beside || undefined}
    role={seeking ? undefined : 'img'} aria-label={seeking ? undefined : live ? t('sound.recording.status', { time: soundTime(total, true) }) : label}>
    {headed && <span className="b-sound-head">
      {live ? <span className="b-sound-dot" aria-hidden="true" />
        : play}
      {heading && <span className="b-sound-heading">{heading}</span>}
      {clock && <span className="b-sound-clock">{time}</span>}
    </span>}
    {beside && play}
    {wave}
    {clock && size === 'line' && !live && (!kept || beside) && <span className="b-sound-clock">{time}</span>}
  </span>
}

/** The time axis above a track: a mark every 1, 2 or 5 × 10ⁿ seconds, about eight across (× zoom). */
export function SoundRuler({ seconds, zoom = 1, label, onSeek, disabled }: { seconds: number; zoom?: number; label: string; onSeek?: (at: number) => void; disabled?: boolean }) {
  const ticks = rulerTicks(seconds, zoom)
  return <div className="b-sound-ruler" aria-label={label} onPointerDown={event => {
    if (disabled || !seconds || !onSeek) return
    const box = event.currentTarget.getBoundingClientRect()
    onSeek(Math.max(0, Math.min(seconds, (event.clientX - box.left) / Math.max(1, box.width) * seconds)))
  }}>{ticks.marks.map(at => <span key={at} data-end={seconds && at / seconds > 0.9 ? '' : undefined} style={{ left: `${seconds ? at / seconds * 100 : 0}%` }}>{soundTime(at, ticks.step >= 1)}</span>)}</div>
}

export function rulerTicks(seconds: number, zoom = 1): { step: number; marks: number[] } {
  const raw = seconds / (8 * zoom)
  const power = 10 ** Math.floor(Math.log10(Math.max(0.01, raw)))
  const step = ([1, 2, 5, 10].find(n => n * power >= raw) ?? 10) * power
  return { step, marks: Array.from({ length: Math.floor(seconds / step) + 1 }, (_, i) => i * step) }
}

/** The highest peak in cells [from, to). */
function top(peaks: ArrayLike<number>, from: number, to: number): number {
  let high = 0
  for (let i = Math.max(0, Math.floor(from)); i < Math.min(peaks.length, Math.max(Math.floor(from) + 1, Math.ceil(to))); i++) high = Math.max(high, peaks[i] ?? 0)
  return Math.min(1, high)
}
/**
 * Issue 32: how high a bar stands (live, kept, line), 0–1. The RMS of its cells, with a little room at the top: a bar
 * covers a dozen cells or more, and the highest of them is near full scale all through ordinary speech, so bars drawn
 * from it stood at the top all the time. The editor's track keeps `top`: there a clipped peak has to show.
 */
export function barLevel(peaks: ArrayLike<number>, from: number, to: number): number {
  const first = Math.max(0, Math.floor(from)), end = Math.min(peaks.length, Math.max(Math.floor(from) + 1, Math.ceil(to)))
  if (end <= first) return 0
  let sum = 0
  for (let i = first; i < end; i++) sum += Math.min(1, peaks[i] ?? 0) ** 2
  return HEADROOM * Math.sqrt(sum / (end - first))
}
const HEADROOM = 0.9
function anyLoud(loud: ArrayLike<boolean> | undefined, from: number, to: number): boolean {
  if (!loud) return true
  for (let i = Math.max(0, Math.floor(from)); i < Math.min(loud.length, Math.max(Math.floor(from) + 1, Math.ceil(to))); i++) if (loud[i]) return true
  return false
}

type Drawing = { peaks: ArrayLike<number>; cell: number; total: number; /** Live: seconds of cells handed so far (`total` may run a frame or two ahead). */ data?: number;
  /** Kept: the cells after "now" draw too, quiet (the part not played yet). */ after?: boolean; overview?: boolean; live?: boolean; shown: number; position?: number; limit?: number; loud?: ArrayLike<boolean>; cuts?: number[]; size: 'line' | 'track' }

/** Seconds between labelled marks on the live ruler: the first of 1, 2, 5, 10 … that leaves `room` pixels between. */
export function liveTick(pixelsPerSecond: number, room = 56): number {
  return [1, 2, 5, 10, 15, 30, 60].find(step => step * pixelsPerSecond >= room) ?? 60
}

/** What the strip draws with, read off the element: its words colour and the theme's 警. */
interface Inks { ink: string; alert: string }
function inks(element: HTMLElement): Inks {
  const style = getComputedStyle(element)
  return { ink: style.color || 'currentColor', alert: style.getPropertyValue('--alert').trim() || style.color }
}
/** Shares of the words colour: bars not played or not speech, the ruler's marks and words, alternate pieces. */
const QUIET = 0.38, MARK = 0.3, WORDS = 0.7, BAND = 0.06, OVER = 0.2

/** The red line that is "now": 警, two pixels, a round knob at the top and the bottom. */
function nowLine(context: CanvasRenderingContext2D, ink: Inks, x: number, top: number, bottom: number) {
  context.globalAlpha = 1; context.fillStyle = ink.alert
  context.fillRect(Math.round(x) - 1, top, 2, bottom - top)
  for (const y of [top + 3, bottom - 3]) { context.beginPath(); context.arc(Math.round(x), y, 3.5, 0, Math.PI * 2); context.fill() }
}

function draw(element: HTMLCanvasElement | null, d: Drawing) {
  const context = element?.getContext?.('2d')
  if (!element || !context) return
  const ratio = window.devicePixelRatio || 1, width = element.clientWidth || 600, height = element.clientHeight || (d.size === 'track' ? 120 : d.live ? 64 : 44)
  // A zoomed Retina track stays within WebKit's bitmap limits; its CSS time axis is unchanged.
  element.width = Math.min(16_384, Math.round(width * ratio)); element.height = Math.round(height * ratio)
  context.setTransform(element.width / width, 0, 0, ratio, 0, 0)
  context.clearRect(0, 0, width, height)
  const ink = inks(element)
  const paint = (share: number, color = ink.ink) => { context.globalAlpha = share; context.fillStyle = color }
  if (d.live) {
    // Voice Memos: "now" stands still at NOW_AT; every bar sits at its own moment, so the bars and the ruler run left.
    const now = Math.round(width * NOW_AT), perSecond = now / d.shown, ruler = 16, floor = height - (d.overview ? OVERVIEW : 0), mid = ruler + (floor - ruler) / 2, half = (floor - ruler) / 2 - 3
    const x = (time: number) => now - (d.total - time) * perSecond
    // The ruler: a mark every half step, a longer one with the time every step, ahead of "now" too.
    const tick = liveTick(perSecond)
    context.font = `10px system-ui`; context.textBaseline = 'top'
    for (let at = Math.max(0, Math.floor((d.total - d.shown) / tick) * tick); x(at) <= width; at += tick / 2) {
      const major = Math.abs(at / tick - Math.round(at / tick)) < 1e-6, left = x(at)
      if (left < -40) continue
      paint(MARK); context.fillRect(Math.round(left), major ? 2 : 8, 1, major ? ruler - 4 : ruler - 10)
      if (major) { paint(WORDS); context.fillText(soundTime(at, true), Math.round(left) + 3, 2) }
    }
    paint(MARK); context.fillRect(0, Math.round(mid), width, 1)
    // The bars: one every `bar + gap` pixels of time, its level (`barLevel`).
    const span = (bar + gap) / perSecond
    paint(1)
    for (let k = Math.max(0, Math.floor((d.total - now / perSecond) / span)); (k + 1) * span <= (d.data ?? d.total); k++) {
      const left = x(k * span)
      if (left + bar < 0) continue
      if (left > width) break
      const h = Math.max(1, barLevel(d.peaks, k * span / d.cell, (k + 1) * span / d.cell) * half)
      if (d.after) paint(k * span < d.total ? 1 : QUIET)
      context.fillRect(left, mid - h, bar, h * 2)
    }
    paint(1)
    nowLine(context, ink, now, ruler, floor)
    if (d.overview && d.data) {
      const y = height - OVERVIEW / 2, played = Math.max(4, Math.min(width - 4, d.total / d.data * width))
      paint(MARK); context.fillRect(0, y - 1, width, 2)
      paint(1); context.fillRect(0, y - 1, played, 2)
      paint(1, ink.alert); context.beginPath(); context.arc(played, y, 4, 0, Math.PI * 2); context.fill()
    }
    return
  }
  const mid = height / 2
  if (d.total <= 0) { paint(MARK); context.fillRect(0, mid, width, 1); context.globalAlpha = 1; return }
  const perPixel = d.total / width
  if (d.size === 'line') {
    // Room at the ends for the playhead's knobs.
    const half = mid - 4
    const played = d.position === undefined ? width : d.position / perPixel
    for (let x = 0; x < width; x += bar + gap) {
      const from = x * perPixel / d.cell, to = (x + bar) * perPixel / d.cell
      const h = Math.max(1, barLevel(d.peaks, from, to) * half)
      paint(x < played ? 1 : QUIET)
      context.fillRect(x, mid - h, bar, h * 2)
    }
    if (d.position !== undefined) nowLine(context, ink, Math.max(1, Math.min(width - 1, played)), 0, height)
  } else {
    const cuts = d.cuts ?? []
    // Every other piece on a band.
    ;[0, ...cuts].forEach((start, index) => {
      if (index % 2 === 0) return
      const end = cuts[index] ?? d.total
      paint(BAND); context.fillRect(start / perPixel, 0, (end - start) / perPixel, height)
    })
    for (let x = 0; x < width; x++) {
      const from = x * perPixel / d.cell, to = (x + 1) * perPixel / d.cell
      const h = Math.max(1, top(d.peaks, from, to) * (mid - 2))
      paint(anyLoud(d.loud, from, to) ? 1 : QUIET)
      context.fillRect(x, mid - h, 1, h * 2)
    }
    paint(QUIET)
    for (const at of cuts) context.fillRect(at / perPixel, 0, 1, height)
  }
  if (d.limit !== undefined && d.total > d.limit) { paint(OVER, ink.alert); context.fillRect(d.limit / perPixel, 0, width, height) }
  context.globalAlpha = 1
}
