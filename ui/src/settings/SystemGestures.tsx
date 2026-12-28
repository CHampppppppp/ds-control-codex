// CFG-INPUT (design 4.1): 系统手势 (TASTE-508: one layer in on 设置 › 光标与按键) — one card per system action (maintainer 2026-11-25): 手柄锁, 摇杆锁, 回车保险, PS, 直达点击 and 装备栏,
// each bound to its built-in gesture and/or to 「按住一组」 (`hold:a+b@秒`). Global only (`input.gestures`); 手柄锁
// and 摇杆锁 always keep at least one gesture. A gesture still on its factory input says 出厂默认 (double L1).
import { useEffect, useRef, useState } from 'react'
import { Circle } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { systemGestureCatalog, type SystemGesture } from '../contracts'
import { comboLabel, gestureSentence, holdSeconds, inputName, parseCombo, systemBindings, systemGesturesObject, withSeconds } from '../core/combos'
import { useUndo } from '../pad/undo'
import { Button, Card, DeleteButton, FieldError, Hint, Inline, Notice, Row, Rows, Select } from '../blocks'
import { OverrideMark } from '../components/ProfileBar'
import { isFactoryGesture } from '../components/CombosPanel'
import { mainWheel } from '../contracts/wheel'
import { wheelNames, wheelTitle } from '../wheel/wheels'
import type { Config } from '../contracts'
import { t } from '../i18n'

/** Every wheel gets a card (maintainer 2026-11-25): the main wheel's carries L2 + R2, the others start unbound and say
 *  their display name, so 「去系统手势」 from the wheel page always lands on a card for that wheel. */
export function withWheelCards(catalog: SystemGesture[], config: Config | null | undefined): SystemGesture[] {
  if (!config) return catalog
  const main = `system_wheel:${mainWheel}`
  const named = catalog.map(item => item.action === main ? { ...item, label: t('gesture.wheel.label', { name: wheelTitle(config, mainWheel) }) } : item)
  const extra = wheelNames(config).filter(name => name !== mainWheel && !catalog.some(item => item.action === `system_wheel:${name}`))
    .map(name => ({ action: `system_wheel:${name}`, label: t('gesture.wheel.label', { name: wheelTitle(config, name) }), description: t('gesture.wheel.hint'), default: '' }))
  const at = named.findIndex(item => item.action === main)
  return at < 0 ? [...named, ...extra] : [...named.slice(0, at + 1), ...extra, ...named.slice(at + 1)]
}

const secondsChoices = Array.from({ length: Math.round((holdSeconds.max - holdSeconds.min) / holdSeconds.step) + 1 }, (_, i) => Math.round((holdSeconds.min + i * holdSeconds.step) * 10) / 10)

/** `bare` (TASTE-508, one layer in on 设置 › 光标与按键): no outer card or sentence (the layer and the context panel have them). */
export function SystemGestures({ model, bare }: { model: DSControlModel; bare?: boolean }) {
  const offer = useUndo()
  const [recording, setRecording] = useState<string | null>(null)
  const [message, setMessage] = useState<string | null>(null)
  const started = useRef<number | null>(null)
  const status = model.snapshot?.recording
  const config = model.fullDraft ?? model.draft
  const catalog = withWheelCards(systemGestureCatalog(model.envelope?.catalog), config)
  const bound = config ? systemBindings(config, catalog) : []
  const write = (next: [string, string][], what: string) => {
    const before = config ? (((config.input as Record<string, unknown> | undefined)?.gestures ?? {}) as Record<string, string>) : {}
    void model.applyParameter('input.gestures', systemGesturesObject(next, catalog))
    offer(what, () => void model.applyParameter('input.gestures', before))
  }
  useEffect(() => () => { if (started.current !== null) model.cancelRecording() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (!recording || !status || started.current === null || status.id <= started.current || status.active) return
    const action = recording, item = catalog.find(entry => entry.action === action)
    started.current = null; setRecording(null)
    if (!status.trigger) { setMessage(status.error ?? t('gesture.cancelled.status')); return }
    const combo = parseCombo(status.trigger)
    if (combo.gesture !== 'hold') { setMessage(t('gesture.holdOnly.error')); return }
    const key = withSeconds(status.trigger, combo.seconds ?? (action === 'system_showApp' ? 0.6 : 1))
    if (bound.some(([existing]) => existing === key)) { setMessage(t('gesture.taken.error', { combo: comboLabel(key), action: catalog.find(entry => entry.action === bound.find(([k]) => k === key)![1])?.label ?? t('gesture.other.name') })); return }
    setMessage(null)
    write([...bound, [key, action]], t('gesture.added.status', { name: item?.label ?? action, combo: comboLabel(key) }))
  }, [status, recording]) // eslint-disable-line react-hooks/exhaustive-deps
  if (!model.draft || !model.envelope || catalog.length === 0) return null
  const record = async (action: string) => {
    setMessage(null)
    started.current = status?.id ?? 0
    setRecording(action)
    if (!await model.startRecording('hold')) { started.current = null; setRecording(null); setMessage(t('gesture.disconnected.error')) }
  }
  // One card per system action: what it does, a row per bound gesture (its words, its time, the red bin), then 录一组.
  const card = (item: SystemGesture) => {
    const mine = bound.filter(([, action]) => action === item.action)
    const last = !!item.required && mine.length <= 1
    const foot = item.armKeys
      ? mine.length === 0 && <Button onClick={() => write([...bound, [item.default, item.action]], t('gesture.restore.status', { name: item.label }))}>{t('gesture.restore.action')}</Button>
      : <Button disabled={recording !== null} icon={<Circle size={13} aria-hidden="true" />} onClick={() => void record(item.action)}>{recording === item.action ? t('gesture.recording.status') : t('gesture.record.action')}</Button>
    return <Card key={item.action} as="fieldset" label={item.label} title={item.label} hint={item.description} data-setting={`input.gestures.${item.action}`} foot={foot || undefined}>
      {mine.length === 0 && <Hint>{t('gesture.unbound.status')}</Hint>}
      <Rows>
        {mine.map(([key]) => {
          const combo = parseCombo(key), label = comboLabel(key), sentence = gestureSentence(key)
          return <Row key={key} title={sentence} hint={last ? t('gesture.required.hint', { name: item.label }) : isFactoryGesture(model, key, item.action) ? t('combos.factory.status') : undefined} error={model.field(`input.gestures.${key}`)}>
            {item.armKeys && combo.gesture === 'seq' && <Select label={t('gesture.key.label', { name: item.label })} value={combo.inputs[0]}
              onValueChange={next => write(bound.map(([k, a]) => [k === key ? `seq:l1>${next}` : k, a]), t('gesture.key.changed.status', { name: item.label, key: inputName(next) }))}>
              {item.armKeys.map(id => <option key={id} value={id}>{t('gesture.key.option.name', { key: inputName(id) })}</option>)}</Select>}
            {combo.seconds !== undefined && <Select label={t('gesture.seconds.label', { name: label })} value={combo.seconds.toFixed(1)}
              onValueChange={next => { const changed = withSeconds(key, Number(next)); if (changed !== key && !bound.some(([k]) => k === changed)) write(bound.map(([k, a]) => [k === key ? changed : k, a]), t('gesture.seconds.changed.status', { name: label, seconds: Number(next).toFixed(1) })) }}>
              {secondsChoices.map(value => <option key={value} value={value.toFixed(1)}>{t('unit.secondsValue.label', { value: value.toFixed(1) })}</option>)}</Select>}
            <DeleteButton disabled={last} label={t('gesture.remove.label', { name: item.label, combo: label })}
              onClick={() => write(bound.filter(([k]) => k !== key), t('gesture.removed.status', { name: item.label, gesture: sentence }))} />
          </Row>
        })}
        {item.action === 'system_returnArm' && model.envelope!.catalog.returnGuardActions && <Row title={t('gesture.returnGuard.label')} mark={<OverrideMark model={model} path="returnGuard" />}>
          <Select label={t('gesture.returnGuard.field.label')} value={model.draft!.returnGuard ?? 'return'} onValueChange={next => model.edit('returnGuard', next)}>
            <option value="return">{t('gesture.returnGuard.default.name')}</option>
            {model.envelope!.catalog.returnGuardActions.filter(id => id !== 'return').map(id => <option key={id} value={id}>{id.startsWith('user:') ? t('gesture.returnGuard.macro.name', { name: id.slice(5) }) : model.envelope!.catalog.actions.find(action => action.id === id)?.label ?? id}</option>)}
          </Select>
        </Row>}
      </Rows>
    </Card>
  }
  const body = <>
    {recording && <Inline><Notice><Circle size={12} aria-hidden="true" /> {t('gesture.recording.hint')}</Notice>
      <Button onClick={() => { model.cancelRecording(); started.current = null; setRecording(null) }}>{t('action.cancel.action')}</Button></Inline>}
    {catalog.map(card)}
    <FieldError>{message}</FieldError>
    <FieldError>{model.field('input.gestures')}</FieldError>
  </>
  if (bare) return body
  return <Card title={t('gesture.title')} hint={t('gesture.always.hint')} help={{ title: t('gesture.title'), paragraphs: [{ text: t('gesture.sticks.hint') }] }}>{body}</Card>
}

