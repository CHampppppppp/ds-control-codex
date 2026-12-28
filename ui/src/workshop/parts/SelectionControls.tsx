import { DecimalField, Row, Rows } from '../../blocks'
import type { Range } from './Waveform'
import { t } from '../../i18n'

/** The same playhead and selection adjustment as the waveform's pointer handles, as numbers. Confirming a number applies it, so a cut that follows uses the typed boundary. */
export function SelectionControls({ total, playhead, selection, playing, onSelect, onSeek, onCommit }: {
  total: number; playhead: number; selection: Range | null; playing: boolean
  onSelect: (range: Range) => void; onSeek: (at: number) => void; onCommit: () => void
}) {
  return <Rows label={t('track.position.label')}>
    <Row title={t('track.playhead.seconds.label')}>
      <DecimalField label={t('track.playhead.seconds.label')} min={0} max={total} step={0.1} decimals={2} disabled={!total || playing} value={playhead} onCommit={at => { onSeek(at); onCommit() }} />
    </Row>
    {selection && ([0, 1] as const).map(edge => {
      const label = edge === 0 ? t('track.selection.start.label') : t('track.selection.end.label')
      return <Row key={edge} title={label}>
        <DecimalField label={label} min={0} max={total} step={0.1} decimals={2} disabled={playing} value={selection[edge]} onCommit={at => {
          onSelect(edge === 0 ? [Math.min(at, selection[1]), selection[1]] : [selection[0], Math.max(at, selection[0])]); onCommit()
        }} />
      </Row>
    })}
  </Rows>
}
