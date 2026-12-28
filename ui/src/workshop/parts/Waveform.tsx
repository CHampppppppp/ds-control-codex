// CFG-REMIND · Workshop part: the voice's waveform, drawn by the shared `SoundStrip` block (REC-LEVEL) from the sources'
// peak summaries. Drag to select, click to put the playhead; PADUI uses its ordinary range pickup / adjustment / release.
// Pieces are told apart by alternating shades, speech (activity.ts) brighter than the quiet around it.
import { useMemo, useRef, type ReactNode } from 'react'
import { ArrowLeftToLine, ArrowRightToLine } from 'lucide-react'
import type { Segment, Source } from '../../contracts/workshop'
import { cellSeconds } from '../../contracts/workshop'
import { length, locate, offsets, pieceLength } from './edit'
import { speech } from './activity'
import { t } from '../../i18n'
import { Moment, SoundStrip } from '../../blocks'

export type Range = [number, number]

export interface WaveformProps {
  sources: Record<string, Source>
  list: Segment[]
  selection: Range | null
  playhead: number
  /** The voice's limit: what lies past it is shaded. */
  limit?: number
  onSelect: (range: Range | null) => void
  onSeek: (at: number) => void
  label?: string
  onCommit?: () => void
  mode?: 'select' | 'cut'
  disabled?: boolean
  onSplit?: (at: number) => void
  onChoose?: (index: number) => void
  header?: ReactNode
  overlay?: ReactNode
  positionStep?: number
}

const step = 0.1

export function Waveform({ sources, list, selection, playhead, limit, onSelect, onSeek, onCommit, label = t('track.wave.name'), mode = 'select', disabled, onSplit, onChoose, header, overlay, positionStep = step }: WaveformProps) {
  const position = useRef<HTMLInputElement>(null)
  const drag = useRef<{ anchor: number; edge?: 'start' | 'end' } | null>(null)
  const total = length(list)
  const flat = useMemo(() => flatten(sources, list), [sources, list])

  const timeAt = (event: { currentTarget: HTMLElement; clientX: number }) => {
    const box = (position.current ?? event.currentTarget).getBoundingClientRect()
    return box.width > 0 ? Math.max(0, Math.min(total, (event.clientX - box.left) / box.width * total)) : 0
  }
  const down: React.PointerEventHandler<HTMLDivElement> = event => {
    if (disabled || event.button > 0 || (event.target as Element).closest('[data-track-interactive]')) return
    const handle = (event.target as Element).closest<HTMLElement>('[data-selection-edge]')
    ;(handle?.querySelector('input') ?? position.current)?.focus({ preventScroll: true })
    const at = timeAt(event), tolerance = total * 10 / Math.max(1, position.current?.getBoundingClientRect().width ?? 1)
    const handleEdge = handle?.dataset.selectionEdge as 'start' | 'end' | undefined
    const edge = mode === 'select' ? handleEdge ?? (selection && Math.abs(at - selection[0]) <= tolerance ? 'start' : selection && Math.abs(at - selection[1]) <= tolerance ? 'end' : undefined) : undefined
    drag.current = { anchor: edge && selection ? selection[edge === 'start' ? 1 : 0] : at, edge }
    event.currentTarget.setPointerCapture?.(event.pointerId)
  }
  const moveTo: React.PointerEventHandler<HTMLDivElement> = event => {
    if (disabled || mode === 'cut' || drag.current === null) return
    const at = timeAt(event)
    if (Math.abs(at - drag.current.anchor) >= 0.02) onSelect([Math.min(drag.current.anchor, at), Math.max(drag.current.anchor, at)])
  }
  const up: React.PointerEventHandler<HTMLDivElement> = event => {
    if (drag.current === null) return
    const at = timeAt(event), from = drag.current.anchor; drag.current = null
    if (disabled) return
    if (mode === 'cut') { onSeek(at); onSplit?.(at); return }
    if (Math.abs(at - from) < 0.02) onSeek(at)
    else onSelect([Math.min(from, at), Math.max(from, at)])
    onCommit?.()
  }
  const percent = (at: number) => `${total > 0 ? at / total * 100 : 0}%`
  return <div className="workshop-wave" data-mode={mode} data-has-clips={!!header}
    onPointerDown={down} onPointerMove={moveTo} onPointerUp={up} onPointerCancel={() => { drag.current = null }}
    onDoubleClick={event => { if (!disabled && mode === 'select') { const found = locate(list, timeAt(event)); if (found) onChoose?.(found.index) } }}>
    <SoundStrip size="track" label={label} peaks={flat.peaks} loud={flat.loud} cuts={flat.cuts} seconds={total} limit={limit} position={playhead} />
    <input ref={position} className="workshop-wave-position" data-pad-cover="inside" type="range" min={0} max={total} step="any" value={playhead}
      data-pad-step={positionStep} aria-label={label} disabled={disabled} aria-valuenow={Number(playhead.toFixed(2))}
      aria-valuetext={selection ? t('track.wave.selected.status', { time: playhead.toFixed(1), start: selection[0].toFixed(1), end: selection[1].toFixed(1) }) : t('unit.secondsValue.label', { value: playhead.toFixed(1) })}
      onChange={event => { onSeek(Number(event.currentTarget.value)); onCommit?.() }} />
    {header}
    {selection && <span className="workshop-wave-selection" style={{ left: percent(selection[0]), width: percent(selection[1] - selection[0]) }} />}
    {selection && (['start', 'end'] as const).map(edge => <span key={edge} className="workshop-selection-handle" data-selection-edge={edge} data-pad-skip=""
      title={t('track.edge.status', { edge: t(edge === 'start' ? 'track.in.name' : 'track.out.name'), seconds: selection[edge === 'start' ? 0 : 1].toFixed(2) })}
      style={{ left: percent(selection[edge === 'start' ? 0 : 1]) }}>
      {edge === 'start' ? <ArrowRightToLine size={18} aria-hidden="true" /> : <ArrowLeftToLine size={18} aria-hidden="true" />}
      <input className="workshop-wave-position" type="range" tabIndex={-1} aria-label={edge === 'start' ? t('track.in.name') : t('track.out.name')} disabled={disabled}
        min={edge === 'start' ? 0 : selection[0]} max={edge === 'start' ? selection[1] : total} step={step} data-pad-step={step}
        value={selection[edge === 'start' ? 0 : 1]} onChange={event => {
          const at = Number(event.currentTarget.value)
          onSelect(edge === 'start' ? [at, selection[1]] : [selection[0], at]); onCommit?.()
        }} />
    </span>)}
    {overlay}
    {/* TASTE-521: over the empty track, the same moment (it lets the clicks through to the track). */}
    {!list.length && <span className="workshop-wave-empty"><Moment compact label={t('track.empty.title')} title={t('track.empty.title')} sentence={t('track.empty.hint')} /></span>}
  </div>
}

/** The edit list as one row of cells for the strip: peaks 0–1, which cells are speech, and where pieces meet. */
export function flatten(sources: Record<string, Source>, list: Segment[]): { peaks: number[]; loud: boolean[]; cuts: number[] } {
  const peaks: number[] = [], loud: boolean[] = [], cuts: number[] = []
  offsets(list).forEach((start, index) => {
    const piece = list[index], source = sources[piece.source]
    if (index > 0) cuts.push(start)
    const count = Math.max(0, Math.round(pieceLength(piece) / cellSeconds))
    if (!source) { for (let i = 0; i < count; i++) { peaks.push(0); loud.push(false) } return }
    const talk = speech(source.rms), first = Math.round(piece.start / cellSeconds)
    for (let i = 0; i < count; i++) {
      const at = (first + i) * cellSeconds
      peaks.push((source.peak[first + i] ?? 0) / 127)
      loud.push(talk.some(([s, e]) => at < e && at + cellSeconds > s))
    }
  })
  return { peaks, loud, cuts }
}
