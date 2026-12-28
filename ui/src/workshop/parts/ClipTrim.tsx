import { useState } from 'react'
import { Button, Drawer, Inline, Row, Rows, Slider } from '../../blocks'
import { minimum } from './edit'
import { t } from '../../i18n'

const tenths = (value: number) => t('unit.secondsValue.label', { value: value.toFixed(1) })

/** A draft in the shared dialog and sliders. Applying makes exactly one undoable edit. */
export function ClipTrim({ seconds, edge, onApply, onClose }: {
  seconds: number; edge: 'start' | 'end'; onApply: (from: number, to: number) => void; onClose: () => void
}) {
  const [from, setFrom] = useState(0), [to, setTo] = useState(seconds)
  // The boundary that was asked for is where the controller starts.
  return <Drawer title={t('clip.trim.title')} onClose={onClose} initialFocus={`[aria-label="${t(edge === 'start' ? 'clip.in.label' : 'clip.out.label')}"]`}>
    <div className="workshop-trim">
      <Rows>
        <Row title={t('clip.in.label')}><Slider label={t('clip.in.label')} min={0} max={to - minimum} step="any" padStep={0.1} value={from} format={tenths} live onCommit={setFrom} /></Row>
        <Row title={t('clip.out.label')}><Slider label={t('clip.out.label')} min={from + minimum} max={seconds} step="any" padStep={0.1} value={to} format={tenths} live onCommit={setTo} /></Row>
      </Rows>
      <Inline>
        <Button size="default" onClick={onClose}>{t('action.cancel.action')}</Button>
        <Button kind="primary" size="default" onClick={() => onApply(from, to)}>{t('clip.trim.action')}</Button>
      </Inline>
    </div>
  </Drawer>
}
