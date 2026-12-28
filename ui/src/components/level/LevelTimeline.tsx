// TASTE-806: the one level-and-timeline strip that recording, playback, 随手记, 提醒 and the 工坊 recorder will share
// (issue triage F1). This task sets its look only; wiring it to real audio is scheduled separately.
//
// Bars of the peak level per slice of time, a head where now is, and the time on the right. Colours and widths
// come from the theme pens (theme/pens.ts), so it follows a theme switch without a reload:
// - played / recorded: the curve colour (板); still to play: quiet;
// - a slice that hit the ceiling: 警, with a line at the ceiling;
// - silence: the bars shrink to a flat row of dots, and the strip says so;
// - paused: the played part goes grey and the head becomes a pause mark.
import type { ReactNode } from 'react'
import { usePens, type Surface } from '../../theme/pens'
import { t } from '../../i18n'
import './level.css'

export type LevelState = 'normal' | 'silent' | 'clipping' | 'paused'

export interface LevelTimelineProps {
  /** Peak per slice, 0–1; 1 is full scale. */
  peaks: readonly number[]
  /** Where the head is, 0–1 of the strip. Recording: how far it has filled. */
  position: number
  state: LevelState
  /** 'record': nothing past the head yet; 'play': the rest of the recording waits past it. */
  mode: 'record' | 'play'
  /** Seconds so far, and (playing) in all. */
  elapsed: number
  total?: number
  surface?: Surface
}

/** At or above this a slice counts as clipped. */
export const CLIP = 0.97
const W = 3, BAR = 2, H = 44, MID = H / 2, FLOOR = 1

export const clock = (seconds: number) => {
  const s = Math.max(0, Math.floor(seconds))
  return `${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`
}

const status: Record<LevelState, Record<'record' | 'play', string | null>> = {
  normal: { record: 'level.recording.status', play: null },
  silent: { record: 'level.silent.status', play: 'level.silent.status' },
  clipping: { record: 'level.clipping.status', play: 'level.clipping.status' },
  paused: { record: 'level.paused.status', play: 'level.paused.status' },
}

export function LevelTimeline({ peaks, position, state, mode, elapsed, total, surface = 'paper' }: LevelTimelineProps) {
  const pen = usePens(surface)
  const width = Math.max(1, peaks.length) * W
  const head = Math.round(Math.min(1, Math.max(0, position)) * peaks.length)
  const paused = state === 'paused'
  const bars: ReactNode[] = peaks.map((raw, i) => {
    const done = i < head
    if (mode === 'record' && !done) return null
    const peak = state === 'silent' && done ? 0 : Math.min(1, Math.max(0, raw))
    const half = Math.max(FLOOR, peak * (MID - 2))
    const fill = peak >= CLIP ? pen.alert : !done ? pen.quiet : paused ? pen.text2 : pen.line
    return <rect key={i} x={i * W} y={MID - half} width={BAR} height={half * 2} fill={fill} />
  })
  const clipped = peaks.some((p, i) => p >= CLIP && (mode === 'play' || i < head))
  const x = head * W
  const key = status[state][mode], label = key ? t(key as Parameters<typeof t>[0]) : null
  const of = total === undefined ? null : t('level.total.label', { total: clock(total) })
  const time = of ? `${clock(elapsed)} ${of}` : clock(elapsed)
  return <div className="level" data-state={state} data-mode={mode} role="img" aria-label={label ? `${label} ${time}` : time}>
    <svg viewBox={`0 0 ${width} ${H}`} preserveAspectRatio="none" aria-hidden="true">
      {mode === 'record' && <line x1={x} y1={MID} x2={width} y2={MID} stroke={pen.grid} strokeWidth={pen.width.hair} vectorEffect="non-scaling-stroke" />}
      {clipped && <>
        <line x1={0} y1={1} x2={width} y2={1} stroke={pen.alert} strokeWidth={pen.width.hair} vectorEffect="non-scaling-stroke" />
        <line x1={0} y1={H - 1} x2={width} y2={H - 1} stroke={pen.alert} strokeWidth={pen.width.hair} vectorEffect="non-scaling-stroke" />
      </>}
      {bars}
      {paused
        ? <g fill={pen.text}><rect x={x - 3} y={MID - 8} width={2} height={16} /><rect x={x + 1} y={MID - 8} width={2} height={16} /></g>
        : <line x1={x} y1={0} x2={x} y2={H} stroke={pen.text} strokeWidth={pen.width.line} vectorEffect="non-scaling-stroke" />}
    </svg>
    <span className="level-side">
      {label && <span className="level-status" style={{ color: state === 'clipping' ? pen.alert : state === 'normal' ? pen.text : pen.text2 }}>
        {state === 'normal' && mode === 'record' && <i className="level-dot" style={{ background: pen.alert }} />}{label}
      </span>}
      <span className="level-time" style={{ color: pen.text2 }}><b style={{ color: pen.text }}>{clock(elapsed)}</b>{of && <span>{of}</span>}</span>
    </span>
  </div>
}
