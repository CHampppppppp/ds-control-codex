import { useEffect, useRef, useState, type ReactNode } from 'react'
import { ArrowLeftToLine, ArrowRightToLine, Maximize2, MousePointer2, Play, RectangleEllipsis, Redo2, Scissors, SplitSquareHorizontal, Square, Undo2, Volume2, ZoomIn, ZoomOut } from 'lucide-react'
import type { Segment, Source } from '../../contracts/workshop'
import { Button, DeleteButton, IconButton, Inline, Row, Rows, Select, SoundRuler, soundTime } from '../../blocks'
import { RowOptions, type RowOption } from '../../pad/RowOptions'
import { length, offsets, pieceLength, split } from './edit'
import { Timeline } from './Timeline'
import { Waveform, type Range } from './Waveform'
import { t } from '../../i18n'

/** mm:ss.cc, the shared sound block's clock (REC-LEVEL). */
export const trackTime = (value: number): string => soundTime(value)

export interface AudioTrackProps {
  sources: Record<string, Source>; list: Segment[]; selection: Range | null; playhead: number
  playing: boolean; disabled?: boolean; limit: number; canUndo: boolean; canRedo: boolean
  onSelect: (range: Range | null) => void; onSeek: (at: number) => void; onChoose: (index: number) => void
  onSplit: (at: number) => void; onKeep: () => void; onRemove: () => void
  onMove: (from: number, to: number) => void; onDelete: (index: number) => void
  onUndo: () => void; onRedo: () => void; onCommit: () => void
  onPlay: () => void; onPlaySelection: () => void; onStop: () => void
  onPlayRange: (range: Range) => void
  onTrim: (index: number, from: number, to: number) => void
}

/** A tool of the track: the shared icon button at the track's size. `pointerOnly`: the controller reaches the same action another way. */
function Icon({ label, children, disabled, pressed, onClick, danger = false, pointerOnly }: { label: string; children: ReactNode; disabled?: boolean; pressed?: boolean; danger?: boolean; onClick: () => void; pointerOnly?: boolean }) {
  const shared = { label, disabled, onClick, tabIndex: pointerOnly ? -1 : undefined, className: 'workshop-track-action', 'aria-pressed': pressed }
  return danger ? <DeleteButton {...shared} /> : <IconButton {...shared} icon={children} />
}

/** A single ripple-edit track: all edits still operate on the shared source-range list. */
export function AudioTrack(props: AudioTrackProps) {
  const { sources, list, selection, playhead, playing, disabled, limit, onSelect, onSeek, onCommit } = props
  const [mode, setMode] = useState<'select' | 'cut'>('select')
  const [zoom, setZoom] = useState(1)
  const [positionStep, setPositionStep] = useState(1)
  const root = useRef<HTMLDivElement>(null)
  const scroll = useRef<HTMLDivElement>(null)
  const total = length(list), hasSelection = !!selection && selection[1] - selection[0] >= 0.01
  const starts = offsets(list)
  const selected = selection ? list.findIndex((piece, i) => Math.abs(starts[i] - selection[0]) < 0.00001 && Math.abs(starts[i] + pieceLength(piece) - selection[1]) < 0.00001) : -1
  const playheadTarget = () => root.current?.querySelector<HTMLInputElement>('.workshop-wave > .workshop-wave-position') ?? null
  const anchorAt = (at: number) => {
    const wave = playheadTarget(), viewport = scroll.current
    if (!wave || !viewport) return null
    const box = wave.getBoundingClientRect(), view = viewport.getBoundingClientRect()
    const ruler = root.current?.querySelector('.b-sound-ruler')?.getBoundingClientRect()
    const x = box.left + (total ? at / total : 0) * box.width
    const left = Math.max(8, view.width > 16 ? view.left + 8 : box.left)
    const right = Math.min(window.innerWidth - 8, view.width > 16 ? view.right - 8 : box.right)
    return { x: Math.max(left, Math.min(right, x)), y: Math.max(8, Math.min(window.innerHeight - 8, ruler?.height ? ruler.bottom : box.top)) }
  }
  useEffect(() => {
    const viewport = scroll.current
    if (!viewport || !viewport.clientWidth || !total) return
    const x = playhead / total * viewport.scrollWidth
    if (x < viewport.scrollLeft + 24 || x > viewport.scrollLeft + viewport.clientWidth - 24) {
      viewport.scrollLeft = Math.max(0, Math.min(viewport.scrollWidth - viewport.clientWidth, x - viewport.clientWidth / 2))
    }
  }, [playhead, total, zoom])
  const markIn = () => { onSelect([playhead, selection && selection[1] > playhead ? selection[1] : total]); onCommit() }
  const markOut = () => { onSelect([selection && selection[0] < playhead ? selection[0] : 0, playhead]); onCommit() }
  const chooseMode = (next: typeof mode) => { setMode(next); onCommit() }
  const scale = (next: number) => { setZoom(Math.max(1, Math.min(16, next))); onCommit() }

  const playheadItems: RowOption[] = [
    { label: t('track.splitHere.action'), icon: <Scissors size={16} />, disabled: disabled || split(list, playhead) === list, onSelect: () => props.onSplit(playhead) },
    { label: t('track.playFrom.action'), icon: <Play size={16} />, disabled: disabled || playhead >= total, onSelect: () => props.onPlayRange([playhead, total]) },
    { label: t('track.stopPlay.action'), disabled: disabled || !playing, onSelect: props.onStop },
    { label: t('undo.action'), disabled: disabled || !props.canUndo, onSelect: props.onUndo },
    { label: t('track.redo.action'), disabled: disabled || !props.canRedo, onSelect: props.onRedo },
  ]

  return <div className="workshop-audio-track" ref={root}>
    <div className="workshop-track-toolbar" role="toolbar" aria-label={t('track.tools.label')} data-pad-group="" tabIndex={0}>
      <div className="workshop-track-toolgroup">
        <Icon label={playing ? t('action.stop.action') : t('track.playAll.action')} disabled={disabled || !total} onClick={playing ? props.onStop : props.onPlay}>{playing ? <Square size={19} /> : <Play size={19} />}</Icon>
        <Icon label={t('track.playSelected.label')} disabled={disabled || !hasSelection} onClick={props.onPlaySelection}><Volume2 size={19} /></Icon>
      </div>
      <div className="workshop-track-toolgroup" data-pad-skip="">
        <Icon label={t('track.tool.select.label')} pressed={mode === 'select'} disabled={disabled} onClick={() => chooseMode('select')} pointerOnly><MousePointer2 size={19} /></Icon>
        <Icon label={t('track.tool.cut.label')} pressed={mode === 'cut'} disabled={disabled} onClick={() => chooseMode('cut')} pointerOnly><Scissors size={19} /></Icon>
      </div>
      <div className="workshop-track-toolgroup">
        <Icon label={t('track.in.label')} disabled={disabled || !total} onClick={markIn}><ArrowRightToLine size={19} /></Icon>
        <Icon label={t('track.out.label')} disabled={disabled || !total} onClick={markOut}><ArrowLeftToLine size={19} /></Icon>
        <Icon label={t('track.split.label')} disabled={disabled || !total} onClick={() => props.onSplit(playhead)}><SplitSquareHorizontal size={19} /></Icon>
        <Icon label={t('track.selectAll.label')} disabled={disabled || !total} onClick={() => { onSelect([0, total]); onCommit() }}><Maximize2 size={19} /></Icon>
        <Icon label={t('track.keep.label')} disabled={disabled || !hasSelection} onClick={props.onKeep}><RectangleEllipsis size={19} /></Icon>
        <Icon label={t('track.remove.label')} disabled={disabled || !hasSelection} onClick={props.onRemove} danger>{null}</Icon>
      </div>
      <div className="workshop-track-toolgroup">
        <Icon label={t('undo.action')} disabled={disabled || !props.canUndo} onClick={props.onUndo}><Undo2 size={19} /></Icon>
        <Icon label={t('track.redo.action')} disabled={disabled || !props.canRedo} onClick={props.onRedo}><Redo2 size={19} /></Icon>
      </div>
      <div className="workshop-track-toolgroup workshop-track-zoom">
        <Icon label={t('track.zoomOut.label')} disabled={disabled || zoom <= 1} onClick={() => scale(zoom / 2)}><ZoomOut size={18} /></Icon>
        <span>{zoom * 100}%</span>
        <Icon label={t('track.zoomIn.label')} disabled={disabled || zoom >= 16} onClick={() => scale(zoom * 2)}><ZoomIn size={18} /></Icon>
        <Icon label={t('track.fit.label')} disabled={disabled || zoom === 1} onClick={() => scale(1)}><Maximize2 size={18} /></Icon>
      </div>
    </div>
    <div className="workshop-position-area" data-pad-options={t('track.playhead.options.action')}>
      <RowOptions label={t('track.playhead.label')} returnFocus={playheadTarget} anchorPoint={() => anchorAt(playhead)} items={playheadItems} />
      <div ref={scroll} className="workshop-track-scroll">
      <div className="workshop-track-content" style={{ width: `${zoom * 100}%` }}>
        <SoundRuler seconds={total} zoom={zoom} label={t('track.ruler.label')} disabled={disabled} onSeek={at => { onSeek(at); onCommit(); playheadTarget()?.focus({ preventScroll: true }) }} />
        <Timeline sources={sources} list={list} onChoose={props.onChoose} onMove={props.onMove} onDelete={props.onDelete} disabled={disabled}
          selected={selected} onPlay={props.onPlayRange} onTrim={props.onTrim} onUndo={props.onUndo} onRedo={props.onRedo}
          canUndo={props.canUndo} canRedo={props.canRedo} playheadTarget={playheadTarget} anchorAt={anchorAt} />
        <Waveform sources={sources} list={list} selection={selection} playhead={playhead} limit={limit} onSelect={onSelect} onSeek={onSeek} onCommit={onCommit}
          mode={mode} disabled={disabled} onSplit={props.onSplit} onChoose={props.onChoose} label={t('track.waveform.label')} positionStep={positionStep}
          overlay={hasSelection && selection && <div className="workshop-track-selection-tools" data-track-interactive="" data-pad-skip="" role="toolbar" aria-label={t('track.selection.label')}
            onPointerDown={event => event.stopPropagation()} style={{ left: `${Math.max(7, Math.min(93, (selection[0] + selection[1]) / 2 / total * 100))}%` }}>
            <Icon label={t('track.keepSelection.label')} disabled={disabled} onClick={props.onKeep} pointerOnly><RectangleEllipsis size={19} /></Icon>
            <Icon label={t('track.removeSelection.label')} disabled={disabled} onClick={props.onRemove} danger pointerOnly>{null}</Icon>
          </div>} />
      </div>
      </div>
    </div>
    <Rows>
      <Row title={t('track.step.label')}>
        <Select label={t('track.step.label')} value={positionStep} onValueChange={value => { setPositionStep(Number(value)); onCommit() }}>
          <option value={1}>{t('track.step.coarse.name')}</option><option value={0.1}>{t('track.step.fine.name')}</option>
        </Select>
      </Row>
    </Rows>
    <Inline>
      <Button disabled={!playheadItems.some(item => !item.disabled)} onClick={() => root.current?.querySelector('.workshop-position-area')?.dispatchEvent(new CustomEvent('padoptions', { cancelable: true }))}>{t('track.playhead.title')}</Button>
      <Button disabled={disabled || !list.length} onClick={() => root.current?.querySelector('.workshop-clips')?.dispatchEvent(new CustomEvent('padoptions', { cancelable: true }))}>{t('track.clips.title')}</Button>
    </Inline>
    <div className="workshop-track-status"><span>{t('track.status.playhead.status', { time: trackTime(playhead) })}{selection && t('track.status.selection.status', { start: trackTime(selection[0]), end: trackTime(selection[1]) })}</span><span>{selected >= 0 && t('track.status.clip.status', { index: selected + 1 })}{t('track.status.total.status', { count: list.length, time: trackTime(total) })}</span></div>
  </div>
}
