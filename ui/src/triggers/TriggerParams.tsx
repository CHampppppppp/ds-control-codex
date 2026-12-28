// 扳机效果的参数控件（移植自上游 TriggerPanel.tsx 的 EffectParams，提交 e4653e82，MIT）。
// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/pages/TriggerParams.tsx 搬来。
// UNIFY：每个参数是共用的 `Row` + `IntegerField`（✕ 进入编辑，↑ ↓ 按步长加减）；原始字节是 `TextField`。
import type { ReactNode } from 'react'
import type { TriggerEffect } from './effects'
import { zoneToTravel } from './calibration'
import { Hint, IntegerField, Inline, Row, TextField } from '../blocks'
import { t } from '../i18n'

/** 整数数值行；format 改显示（例如把区号显示成行程百分比）。 */
export function Param(props: { label: string; value: number; min: number; max: number; onChange: (v: number) => void; format?: (v: number) => string; step?: number }) {
  return <Row title={props.label} range={`${props.min}–${props.max}`}>
    <IntegerField label={props.label} value={props.value} min={props.min} max={props.max} step={props.step ?? 1} unit={props.format?.(props.value)} onCommit={props.onChange} />
  </Row>
}

export function EffectParams({ effect: e, zones, set, onChange }: { effect: TriggerEffect; zones: number[]; set: (k: string, v: unknown) => void; onChange: (e: TriggerEffect) => void }): ReactNode {
  const zone = (v: number) => `${Math.round(zoneToTravel(v, zones) * 100)}%`
  const name = (key: string) => t.of('trigger.param', `${key}.label`)
  switch (e.type) {
    case 'off':   // TASTE-701: the name says it; the curves are drawn on the graph
    case 'forceCurve':
    case 'vibrationCurve':
      return null
    case 'weapon':
      return (
        <>
          <Param label={name('start')} value={e.start} min={2} max={7} onChange={(v) => onChange({ ...e, start: v, end: Math.max(e.end, v + 1) })} format={(v) => zone(v + 1)} />
          <Param label={name('break')} value={e.end} min={e.start + 1} max={8} onChange={(v) => set('end', v)} format={(v) => zone(v + 1)} />
          <Param label={name('strength')} value={e.strength} min={1} max={8} onChange={(v) => set('strength', v)} />
        </>
      )
    case 'bow':
      return (
        <>
          <Param label={name('start')} value={e.start} min={0} max={8} onChange={(v) => onChange({ ...e, start: v, end: Math.max(e.end, v + 1) })} format={zone} />
          <Param label={name('end')} value={e.end} min={e.start + 1} max={8} onChange={(v) => set('end', v)} format={(v) => zone(v + 1)} />
          <Param label={name('strength')} value={e.strength} min={1} max={8} onChange={(v) => set('strength', v)} />
          <Param label={name('snap')} value={e.snapForce} min={1} max={8} onChange={(v) => set('snapForce', v)} />
        </>
      )
    case 'galloping':
      return (
        <>
          <Param label={name('start')} value={e.start} min={0} max={8} onChange={(v) => onChange({ ...e, start: v, end: Math.max(e.end, v + 1) })} format={zone} />
          <Param label={name('end')} value={e.end} min={e.start + 1} max={9} onChange={(v) => set('end', v)} format={(v) => zone(v + 1)} />
          <Param label={name('firstFoot')} value={e.firstFoot} min={0} max={6} onChange={(v) => onChange({ ...e, firstFoot: v, secondFoot: Math.max(e.secondFoot, v + 1) })} />
          <Param label={name('secondFoot')} value={e.secondFoot} min={e.firstFoot + 1} max={7} onChange={(v) => set('secondFoot', v)} />
          <Param label={name('frequency')} value={e.frequency} min={1} max={255} onChange={(v) => set('frequency', v)} />
        </>
      )
    case 'machine':
      return (
        <>
          <Param label={name('start')} value={e.start} min={0} max={8} onChange={(v) => onChange({ ...e, start: v, end: Math.max(e.end, v + 1) })} format={zone} />
          <Param label={name('end')} value={e.end} min={e.start + 1} max={9} onChange={(v) => set('end', v)} format={(v) => zone(v + 1)} />
          <Param label={name('amplitudeA')} value={e.amplitudeA} min={0} max={7} onChange={(v) => set('amplitudeA', v)} />
          <Param label={name('amplitudeB')} value={e.amplitudeB} min={0} max={7} onChange={(v) => set('amplitudeB', v)} />
          <Param label={name('frequency')} value={e.frequency} min={1} max={255} onChange={(v) => set('frequency', v)} />
          <Param label={name('period')} value={e.period} min={0} max={100} onChange={(v) => set('period', v)} />
        </>
      )
    case 'raw':
      return (
        <>
          <Inline label={t('trigger.raw.label')}>
            {e.bytes.map((b, i) => (
              <TextField key={i} label={t('trigger.raw.byte.label', { index: i })} className="trigger-byte" width="3.4em" maxLength={2} value={b.toString(16).padStart(2, '0')}
                onCommit={(text) => {
                  const v = parseInt(text, 16)
                  const next = [...e.bytes]
                  next[i] = Number.isFinite(v) ? v & 0xff : 0
                  set('bytes', next)
                }} />
            ))}
          </Inline>
          <Hint>{t('trigger.raw.hint')}</Hint>
        </>
      )
    default:
      return null
  }
}
