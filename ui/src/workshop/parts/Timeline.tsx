// CFG-REMIND · Workshop: proportional clip strip, using PADUI groups, segments and Options menus.
import { useRef, useState } from 'react'
import { ChevronLeft, ChevronRight, GripVertical, Play } from 'lucide-react'
import type { Segment, Source } from '../../contracts/workshop'
import { DeleteButton, DeleteIcon, IconButton } from '../../blocks'
import { length, offsets, pieceLength } from './edit'
import { RowOptions, type RowOptionsPoint } from '../../pad/RowOptions'
import { ClipTrim } from './ClipTrim'
import type { Range } from './Waveform'
import { t } from '../../i18n'

const clipType = 'application/x-ds-workshop-clip'

export interface TimelineProps {
  sources: Record<string, Source>
  list: Segment[]
  onChoose: (index: number) => void
  onMove: (from: number, to: number) => void
  onDelete: (index: number) => void
  disabled?: boolean
  selected: number
  onPlay: (range: Range) => void
  onTrim: (index: number, from: number, to: number) => void
  onUndo: () => void
  onRedo: () => void
  canUndo: boolean
  canRedo: boolean
  playheadTarget: () => HTMLElement | null
  anchorAt: (at: number) => RowOptionsPoint | null
}

export function Timeline({ sources, list, onChoose, onMove, onDelete, disabled, selected, onPlay, onTrim, onUndo, onRedo, canUndo, canRedo, playheadTarget, anchorAt }: TimelineProps) {
  const group = useRef<HTMLDivElement>(null), buttons = useRef(new Map<number, HTMLButtonElement>())
  const pending = useRef<number | null>(null), current = useRef(0), count = useRef(list.length)
  count.current = list.length
  const [trimming, setTrimming] = useState<{ index: number; seconds: number; edge: 'start' | 'end' } | null>(null)
  const starts = offsets(list)
  const total = length(list)
  const index = Math.max(0, Math.min(list.length - 1, selected >= 0 ? selected : current.current))
  const target = () => {
    const i = Math.max(0, Math.min(count.current - 1, pending.current ?? current.current))
    pending.current = null
    const element = buttons.current.get(i) ?? playheadTarget()
    element?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' })
    return element
  }
  const refocus = () => requestAnimationFrame(() => {
    if (!document.querySelector('dialog[open], [role="menu"]')) target()?.focus({ preventScroll: true })
  })
  const mutate = (at: number, action: () => void) => { pending.current = at; action(); refocus() }
  const movePiece = (from: number, to: number) => mutate(to, () => onMove(from, to))
  const deletePiece = (at: number) => mutate(at, () => onDelete(at))
  const closeTrim = () => { setTrimming(null); refocus() }
  return <div ref={group} className="workshop-clips" role="group" aria-label={t('clip.bar.label')} data-pad-group="" data-pad-options={t('track.clips.options.action')} tabIndex={0}
    aria-disabled={disabled || !list.length || undefined}>
    <ol className="workshop-timeline" aria-label={t('clip.label')} data-pad-segments="" data-track-interactive="" onPointerDown={event => event.stopPropagation()}>
      {list.map((piece, index) => {
      const name = t('clip.name.label', { index: index + 1, name: sources[piece.source]?.name ?? t('clip.label'), seconds: pieceLength(piece).toFixed(1) })
      return <li key={index} data-selected={selected === index} style={{ left: `${starts[index] / total * 100}%`, width: `${pieceLength(piece) / total * 100}%` }}
        title={t('clip.range.status', { start: starts[index].toFixed(1), end: (starts[index] + pieceLength(piece)).toFixed(1) })}
        onDragOver={event => { if (!disabled && event.dataTransfer.types.includes(clipType)) event.preventDefault() }}
        onDrop={event => {
          if (!event.dataTransfer.types.includes(clipType)) return
          event.preventDefault(); event.stopPropagation()
          if (disabled) return
          const value = event.dataTransfer.getData(clipType)
          if (!/^\d+$/.test(value)) return
          const from = Number(value)
          if (from < list.length) movePiece(from, index)
        }}>
        <button ref={button => { if (button) buttons.current.set(index, button); else buttons.current.delete(index) }}
          type="button" className="workshop-piece" disabled={disabled} draggable={!disabled} title={name}
          data-pad-current={index === (selected >= 0 ? selected : current.current) ? '' : undefined} aria-pressed={selected === index}
          onFocus={() => { current.current = index; if (selected !== index) onChoose(index) }} onClick={() => { if (selected !== index) onChoose(index) }} aria-label={t('clip.select.label', { name })}
          onDragStart={event => { event.dataTransfer.setData(clipType, String(index)); event.dataTransfer.effectAllowed = 'move' }}><GripVertical size={12} aria-hidden="true" /><span>{name}</span></button>
        <span className="workshop-piece-tools" data-pad-skip="">
          <IconButton tabIndex={-1} label={t('clip.earlier.label', { index: index + 1 })} icon={<ChevronLeft size={14} aria-hidden="true" />} disabled={disabled || index === 0} onClick={() => movePiece(index, index - 1)} />
          <IconButton tabIndex={-1} label={t('clip.later.label', { index: index + 1 })} icon={<ChevronRight size={14} aria-hidden="true" />} disabled={disabled || index === list.length - 1} onClick={() => movePiece(index, index + 1)} />
          <DeleteButton tabIndex={-1} label={t('clip.delete.label', { index: index + 1 })} disabled={disabled} onClick={() => deletePiece(index)} />
        </span>
      </li>
    })}
    </ol>
    {/* TASTE-521: no clips is no sound; the empty track's moment (Waveform) says what to do. */}
    <RowOptions label={t('clip.label')} returnFocus={target} anchorPoint={() => anchorAt(starts[index] ?? 0)} items={[
      { label: t('clip.play.action'), icon: <Play size={16} />, disabled: disabled || !list[index], onSelect: () => onPlay([starts[index], starts[index] + pieceLength(list[index])]) },
      { label: t('clip.remove.action'), icon: <DeleteIcon size={16} />, disabled: disabled || !list[index], onSelect: () => deletePiece(index) },
      ...(['start', 'end'] as const).map(edge => ({ label: edge === 'start' ? t('clip.adjustIn.action') : t('clip.adjustOut.action'), disabled: disabled || !list[index], onSelect: () => setTrimming({ index, edge, seconds: pieceLength(list[index]) }) })),
      { label: t('clip.moveEarlier.action'), disabled: disabled || index <= 0, onSelect: () => movePiece(index, index - 1) },
      { label: t('clip.moveLater.action'), disabled: disabled || index >= list.length - 1, onSelect: () => movePiece(index, index + 1) },
      { label: t('undo.action'), disabled: disabled || !canUndo, onSelect: onUndo },
      { label: t('track.redo.action'), disabled: disabled || !canRedo, onSelect: onRedo },
    ]} />
    {trimming && <ClipTrim seconds={trimming.seconds} edge={trimming.edge} onClose={closeTrim}
      onApply={(from, to) => { pending.current = trimming.index; onTrim(trimming.index, from, to); closeTrim() }} />}
  </div>
}
