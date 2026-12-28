// 扳机（R6）：上游 DualSense Haptic Designer 的 TriggerPanel（提交 e4653e82，MIT）经 VoiceCoil 实验室
// （ds-control-voicecoil @ 9f0ab4e，lab-ui/src/pages/Triggers.tsx）搬来；效果模型、预设文件、校准、DS Control 预设换算都是实验室原样。
//
// CFG-TRIGGER 改版（维护人真机反馈 2026-11-24）：这一页是**一个效果的工作台**，不再左右各一个编辑器。
// - 正在编辑的这一个效果同时放在 L2 和 R2 上，拉哪只都能感受（`triggerAudition`，振动曲线换区重发由 App 做，USB / 蓝牙一样）。
// - 只有一种编辑方式：实验室的曲线（一条折线 + 控制点，背后是 10 个区实际得到的强度）。新曲线是一条水平线；拉高最后一个点
//   就是线性；加点做出台阶（确认墙）或递增。振动曲线一样，选中的点多一行频率（维护人 2026-11-24，不做 Bézier）。
// - 手柄：✕ 拿起曲线；← → 选点，✕ 抓住点（像按住鼠标左键）十字键挪 / 右摇杆拖，再 ✕ 放下；△ 加点，Options 删点。
//   控制点和扳机位置无关，扳机只管试手感。
// - 击发 / 拉弓 / 马蹄 / 机枪是扳机固件的固定参数效果，不是曲线：单独的「固件效果」入口，用数值行调。
// - UNIFY：只有「拿起」曲线（或固件效果图）时才把效果送到扳机、L2 / R2 归试手感；放下后扳机上没有效果，L2 / R2 一按就翻页。
// - 起个名字，△ 存进效果库（`triggerEffects.library`）。配到哪个用途「后面再说」：用途表在设置页（手柄 › 扳机）。
// - 效果库列表、校准行程、导入 / 导出是底下一排的次要入口（弹窗）。
import { useEffect, useRef, useState } from 'react'
import { Download, FolderOpen, Save } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { BridgeClient } from '../bridge'
import type { WorkshopEvent } from '../contracts/workshop'
import { effectNamePattern, maxLibrary, type LibraryEntry, type TriggerEvent } from '../contracts/triggers'
import { ActionRow, Button, Card, DeleteButton, Drawer, Hint, Inline, Moment, Notice, RenameButton, Row, Rows, Segmented, Select, SlabPanel, TextField } from '../blocks'
import { More } from '../pad/More'
import { unsavedQuestion } from '../workshop/unsaved'
import { useShown } from '../lights/model'
import { t } from '../i18n'
import { defaultEffect, toCurveEffect, type TriggerEffect, type TriggerEffectType } from './effects'
import { makePreset, parsePresets, serializePresets } from './presets'
import { fromLocal, setCalibration, zoneToTravel, zonesFor } from './calibration'
import { DS_CONTROL_PRESETS, toEffect } from './dsControl'
import { audition, fileBase, followLive, releaseTriggers, trigger } from './live'
import { CalibrationWizard, useTriggerCalibration } from './CalibrationWizard'
import { EffectParams, Param } from './TriggerParams'
import { asType, CurveEditor, deeperSide, flatCurve, isCurve, ProfileGraph, type CurveEffect } from './TriggerGraph'
import { effectsBlock } from './TriggerUses'
import { same } from '../core/profiles'

type Kind = 'forceCurve' | 'vibrationCurve' | 'special'
const KINDS: Kind[] = ['forceCurve', 'vibrationCurve', 'special']
const FIRMWARE: TriggerEffectType[] = ['weapon', 'bow', 'galloping', 'machine']
const START: CurveEffect = flatCurve()
const failure = (value: unknown) => value instanceof Error ? value.message : String(value)
/** L2 / R2 feel the effect only while the curve (or the firmware graph) is picked up; put down, they page again. */
const kindOf = (e: TriggerEffect): Kind => e.type === 'forceCurve' || e.type === 'vibrationCurve' ? e.type : 'special'

/** 效果库的名字：从页面上的名字推一个合规的（小写字母、数字、-）。 */
export function libraryName(name: string): string {
  const s = name.toLowerCase().replace(/[^a-z0-9-]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40)
  return effectNamePattern.test(s) ? s : ''
}
const taken = (library: Record<string, LibraryEntry>, key: string) => !!library[key] || key === 'off' || DS_CONTROL_PRESETS.some((p) => p.name === key)
/** 存进效果库用的键：打开过的就是原来那个；否则从名字推，推不出（例如中文名）用 effect-N；和已有的重名加 -2、-3。 */
export function libraryKey(library: Record<string, LibraryEntry>, name: string, opened: string | null): string {
  if (opened && library[opened]) return opened
  const base = libraryName(name) || 'effect'
  if (base !== 'effect' && !taken(library, base)) return base
  for (let i = base === 'effect' ? 1 : 2; ; i++) {
    const key = `${base.slice(0, 36)}-${i}`
    if (!taken(library, key)) return key
  }
}

export interface TriggersProps {
  model: DSControlModel
  client: BridgeClient
  emit: (event: WorkshopEvent) => void
  changed: (dirty: boolean) => void
}

export interface TriggersProps {
  model: DSControlModel
  client: BridgeClient
  emit: (event: WorkshopEvent) => void
  changed: (dirty: boolean) => void
}

export function Triggers({ model, client, emit, changed }: TriggersProps) {
  const [effect, setEffectState] = useState<TriggerEffect>(START)
  const effectRef = useRef(effect)
  effectRef.current = effect
  const [name, setName] = useState('')
  const [opened, setOpened] = useState<string | null>(null)
  const [point, setPoint] = useState(1)
  // TB-01: what the bench was opened from (or last saved as); null: an import, stored nowhere yet. Unsaved is a
  // difference from it, not a flag set by every edit — a grab put back (✕ then ○) or a press on the curve to feel it
  // used to count as a change.
  const [baseline, setBaseline] = useState<{ effect: TriggerEffect; name: string } | null>({ effect: START, name: '' })
  const dirty = !baseline || name !== baseline.name || !same(effect, baseline.effect)
  const [msg, setMsg] = useState<{ text: string; error?: boolean } | null>(null)
  const [dialog, setDialog] = useState<'library' | 'calibrate' | null>(null)
  // The effect is on the triggers only while the curve (or the firmware graph) is picked up: with the controller, ✕ on
  // it (the engine's `padhold`); with the mouse, a press on it until focus leaves. Otherwise the triggers are free and
  // L2 / R2 turn the page with one press.
  const [feeling, setFeeling] = useState(false)
  const bench = useRef<HTMLDivElement>(null)
  const calibration = useTriggerCalibration()
  const zones = { L2: zonesFor(calibration, 'L2'), R2: zonesFor(calibration, 'R2') }
  const hid = model.snapshot?.connection.state === 'connected'
  const library = effectsBlock(model).library ?? {}
  const cue = (event: TriggerEvent) => { if (client.isActive) void trigger(client, 'triggerEvent', { name: `trigger-${event}` }).catch(() => undefined) }

  useEffect(() => { changed(dirty); return () => changed(false) }, [dirty, changed])
  useEffect(() => followLive(client), [client])
  useEffect(() => {
    if (!client.isActive) return
    void trigger(client, 'triggerCalibration', { action: 'get' }).then((r) => setCalibration(fromLocal(r.calibration ?? {}))).catch(() => undefined)
  }, [client])
  useEffect(() => {
    const root = bench.current
    if (!root) return
    const inHold = (target: EventTarget | null) => target instanceof Element && !!target.closest('[data-pad-hold]')
    const held = (event: Event) => setFeeling((event as CustomEvent<boolean>).detail)
    const pressed = (event: Event) => { if (inHold(event.target)) setFeeling(true) }
    const left = (event: FocusEvent) => { if (!inHold(event.relatedTarget)) setFeeling(false) }
    root.addEventListener('padhold', held); root.addEventListener('pointerdown', pressed); root.addEventListener('focusout', left)
    return () => { root.removeEventListener('padhold', held); root.removeEventListener('pointerdown', pressed); root.removeEventListener('focusout', left) }
  }, [])
  // ST-12: turned to another tool (the page is hidden, not unmounted): put down, so the triggers go back to paging.
  useShown(bench, shown => { if (!shown) setFeeling(false) })
  // 拿起时这一个效果同时在两只扳机上；放下就停。校准时让给校准向导。离开本页两只都停。
  useEffect(() => {
    if (dialog === 'calibrate' || !hid || !client.isActive) return
    if (feeling) void audition(client, { L2: effect, R2: effect }); else releaseTriggers(client)
  }, [effect, feeling, dialog, hid, client])
  useEffect(() => () => void window.setTimeout(() => releaseTriggers(client), 0), [client])
  // The editor of another kind is another element: what was picked up is gone, so it is put down.
  const shownKind = kindOf(effect)
  useEffect(() => { setFeeling(false) }, [shownKind])

  const edit = (next: TriggerEffect) => { setEffectState(toCurveEffect(next)) }
  const load = (next: TriggerEffect, label: string, key: string | null) => {
    const shown = toCurveEffect(next)
    setEffectState(shown); setName(label); setOpened(key); setBaseline({ effect: shown, name: label }); setPoint(0)
  }
  const kind = kindOf(effect)
  const chooseKind = (next: Kind) => {
    if (next === kind) return
    if (next === 'special') edit(defaultEffect('weapon'))
    else edit(isCurve(effect) ? asType(effect, next) : flatCurve(next))
    emit('select')
  }
  /** ST-12: opening something else over unsaved work asks first, as the voice editor does. */
  const mayLeave = async () => !dirty || await model.confirmDiscard(unsavedQuestion([t('workshop.tool.trigger.name')]))
  const discard = () => {
    if (!baseline) return
    setEffectState(baseline.effect); setName(baseline.name); setPoint(0); setMsg(null); emit('undo')
  }
  const fromPreset = async (presetName: string) => {
    const p = DS_CONTROL_PRESETS.find((x) => x.name === presetName)
    if (!p || !await mayLeave()) return
    edit(toEffect(p.trigger))   // 转成曲线，字节不变（dsControl.test.ts）
    setOpened(null); setName(p.feel); setPoint(0)
    setMsg({ text: t('trigger.preset.started.status', { name: p.feel }) }); emit('select')
  }

  const key = libraryKey(library, name, opened)
  const full = !library[key] && Object.keys(library).length >= maxLibrary
  const save = async () => {
    if (full) { emit('save-failed'); return }
    const label = name.trim().slice(0, 40)
    const entry: LibraryEntry = { trigger: 'both', effect: toCurveEffect(effect), ...(label && label !== key ? { label } : {}) }
    const ok = await model.applyParameter('triggerEffects.library', { ...library, [key]: entry })
    setMsg(ok ? { text: t('trigger.save.done.status', { name: label || key }) } : { text: model.field('triggerEffects.library') ?? t('trigger.save.failed.error'), error: true })
    emit(ok ? 'saved' : 'save-failed')
    if (ok) { setOpened(key); setBaseline({ effect, name }) }
  }

  const exportJson = async () => {
    const base = fileBase(name.trim() || key)
    const text = serializePresets([makePreset(base, 'both', effect)])
    try {
      const r = await trigger(client, 'triggerFile', { action: 'save', name: `${base}.triggers.json`, text })
      if (r.saved) { cue('export'); setMsg({ text: t('trigger.export.done.status', { file: `${base}.triggers.json` }) }) }
    } catch (e) { setMsg({ text: t('trigger.export.failed.error', { reason: failure(e) }), error: true }); emit('save-failed') }
  }
  const importJson = async () => {
    try {
      if (!await mayLeave()) return
      const r = await trigger(client, 'triggerFile', { action: 'open' })
      if (r.text == null) return
      const list = parsePresets(r.text)
      const p = list.find((x) => x.trigger === 'both') ?? list.find((x) => x.trigger === 'R2') ?? list[0]
      if (!p) { setMsg({ text: t('trigger.import.empty.error'), error: true }); emit('save-failed'); return }
      load(p.effect, p.name.replace(/\s*(L2|R2)$/, '').trim(), null); setBaseline(null)
      setMsg({ text: t('trigger.import.done.status', { name: p.name }) }); cue('import')
    } catch (e) { setMsg({ text: t('trigger.import.failed.error', { reason: failure(e) }), error: true }); emit('save-failed') }
  }

  const at = isCurve(effect) ? Math.min(point, effect.points.length - 1) : 0
  const selected = isCurve(effect) ? effect.points[at] : null
  const setFrequency = (hz: number) => {
    if (effect.type !== 'vibrationCurve') return
    edit({ ...effect, points: effect.points.map((p, i) => (i === at ? { ...p, f: hz } : p)) }); cue('nudge')
  }
  // ST-12 (STAGE 编辑画布): the travel (left to right) and what it answers with (up) are the canvas; beside it the kind and
  // the numbers of the picked point or the firmware effect; under it what to start from, its name, and the one row of actions.
  return (
    <div ref={bench} className="trigger-page" data-pad-triggers="feel" data-feeling={feeling || undefined}>
      <SlabPanel canvas label={t('workshop.tool.trigger.name')} title={name.trim() || t('trigger.untitled.name')}
        hint={hid ? t.of('trigger.kind', `${kind}.name`) : t('trigger.disconnected.hint')}
        reading={selected ? t('trigger.point.strength.status', { value: selected.y.toFixed(1) }) : undefined}
        foot={<>
          <Inline>
            <Button onClick={() => { setDialog('library'); emit('open') }}>{t('trigger.library.open.action', { count: Object.keys(library).length })}</Button>
            <Select label={t('trigger.preset.label')} value="" onValueChange={next => void fromPreset(next)}>
              <option value="">{t('trigger.preset.placeholder.label')}</option>
              {DS_CONTROL_PRESETS.map((p) => <option key={p.name} value={p.name}>{p.feel}</option>)}
            </Select>
            <TextField label={t('trigger.name.label')} value={name} placeholder={t('trigger.name.hint')} maxLength={40} width="14em" onCommit={setName} />
            <Hint>{full ? t('trigger.library.full.hint', { count: maxLibrary }) : t('trigger.save.as.hint', { key })}</Hint>
          </Inline>
          {msg && <Notice tone={msg.error ? 'error' : undefined}>{msg.text}</Notice>}
          <More label={t('trigger.more.label')}>
            <Inline label={t('trigger.more.label')}>
              <Button onClick={() => { setDialog('calibrate'); emit('open') }} title={t('trigger.calibrate.hint')}>{t('trigger.calibrate.action')}</Button>
              <Button icon={<FolderOpen size={14} aria-hidden="true" />} onClick={() => void importJson()}>{t('action.import.action')}</Button>
              <Button icon={<Download size={14} aria-hidden="true" />} onClick={() => void exportJson()}>{t('action.export.action')}</Button>
            </Inline>
          </More>
          <ActionRow spread>
            <Button size="default" disabled={!dirty || !baseline} onClick={discard}>{t('workshop.discard.action')}</Button>
            <Button kind="primary" size="default" data-pad-primary disabled={full} icon={<Save size={14} aria-hidden="true" />} onClick={() => void save()}>
              {opened && library[opened] ? t('trigger.save.again.action') : t('trigger.save.action')}
            </Button>
          </ActionRow>
        </>}
        side={<Card title={t('trigger.effect.title')}>
          <Rows>
            <Row title={t('trigger.kind.label')}>
              <Segmented label={t('trigger.kind.label')} value={kind} onChange={chooseKind} options={KINDS.map((k) => ({ value: k, label: t.of('trigger.kind', `${k}.name`) }))} />
            </Row>
            {isCurve(effect) && selected && <Row title={t('trigger.point.label', { index: at + 1, count: effect.points.length })}>
              <span role="status">{t('trigger.point.travel.status', { value: Math.round(zoneToTravel(selected.x, zones[deeperSide()]) * 100) })}</span>
            </Row>}
            {effect.type === 'vibrationCurve' && selected && <Param label={t('trigger.point.frequency.label', { index: at + 1 })} value={selected.f ?? effect.frequency} min={1} max={255} step={5} onChange={setFrequency} />}
            {kind === 'special' && <>
              <Row title={t('trigger.firmware.kind.label')}>
                <Select label={t('trigger.firmware.kind.label')} value={effect.type} onValueChange={(next) => { edit(defaultEffect(next as TriggerEffectType)); emit('select') }}>
                  {FIRMWARE.map((type) => <option key={type} value={type}>{t.of('trigger.firmware', `${type}.name`)}</option>)}
                  {effect.type === 'raw' && <option value="raw">{t('trigger.firmware.raw.name')}</option>}
                </Select>
              </Row>
              <EffectParams effect={effect} zones={zones.R2} set={(k, v) => edit({ ...effect, [k]: v } as TriggerEffect)} onChange={edit} />
            </>}
          </Rows>
        </Card>}>
        {isCurve(effect) && selected
          ? <div className="trigger-canvas"><CurveEditor effect={effect} onChange={edit} selected={at} onSelect={setPoint} zones={zones} cue={cue} /></div>
          : <div className="trigger-feel" tabIndex={0} role="group" aria-label={t('trigger.feel.label')} data-pad-hold={`back:${t('trigger.feel.drop.hint')}`}>
            <ProfileGraph effect={effect} zones={zones} />
          </div>}
      </SlabPanel>

      {dialog === 'library' && <Drawer wide title={t('trigger.library.title')} onClose={() => { setDialog(null); emit('stop') }}>
        <LibraryList model={model} emit={emit} onOpen={async (entryKey, entry) => {
          if (!await mayLeave()) return
          load(entry.effect, entry.label ?? entryKey, entryKey); setDialog(null)
          setMsg({ text: t('trigger.library.opened.status', { name: entry.label ?? entryKey }) }); emit('open')
        }} onClose={() => { setDialog(null); emit('stop') }} />
      </Drawer>}
      {dialog === 'calibrate' && <Drawer wide title={t('trigger.calibrate.title')} onClose={() => setDialog(null)}>
        <CalibrationWizard client={client} hid={hid} cue={cue} onClose={() => { setDialog(null); emit('stop') }}
          restore={() => { if (feeling) void audition(client, { L2: effectRef.current, R2: effectRef.current }); else releaseTriggers(client) }} />
      </Drawer>}
    </div>
  )
}

/** 效果库（`triggerEffects.library`）：打开到工作台、改显示名、删除。 */
function LibraryList({ model, emit, onOpen, onClose }: { model: DSControlModel; emit: (event: WorkshopEvent) => void; onOpen: (key: string, entry: LibraryEntry) => void | Promise<void>; onClose: () => void }) {
  const library = effectsBlock(model).library ?? {}
  const [renaming, setRenaming] = useState<string | null>(null)
  const [note, setNote] = useState<{ text: string; error?: boolean } | null>(null)
  const write = async (next: Record<string, LibraryEntry>, done: string, failed: string) => {
    const ok = await model.applyParameter('triggerEffects.library', next)
    setNote(ok ? { text: done } : { text: model.field('triggerEffects.library') ?? failed, error: true })
    return ok
  }
  const rename = async (key: string, typed: string) => {
    const label = typed.trim().slice(0, 40)
    const entry = { ...library[key] }
    if (label && label !== key) entry.label = label; else delete entry.label
    const ok = await write({ ...library, [key]: entry }, t('trigger.library.renamed.status', { name: label || key }), t('trigger.library.rename.error'))
    emit(ok ? 'saved' : 'save-failed'); if (ok) setRenaming(null)
  }
  const remove = async (key: string) => {
    const next = { ...library }; delete next[key]
    emit(await write(next, t('trigger.library.deleted.status', { name: key }), t('trigger.library.inUse.error', { name: key })) ? 'remove' : 'save-failed')
  }
  const keys = Object.keys(library).sort()
  return <div className="trigger-library" aria-label={t('trigger.library.list.label')}>
    {note && <Notice tone={note.error ? 'error' : undefined}>{note.text}</Notice>}
    <Rows>{keys.map((key) => <Row key={key} title={library[key].label ? t('trigger.library.entry.label', { label: library[key].label!, key }) : key}>
      {renaming === key
        ? <><TextField label={t('trigger.library.newName.label', { name: key })} value={library[key].label ?? key} maxLength={40} onCommit={(next) => void rename(key, next)} />
          <Button onMouseDown={event => event.preventDefault()} onClick={() => setRenaming(null)}>{t('action.cancel.action')}</Button></>
        : <><Button onClick={() => void onOpen(key, library[key])}>{t('action.open.action')}</Button>
          <RenameButton of={key} onClick={() => setRenaming(key)} />
          <DeleteButton of={key} onClick={() => void remove(key)} /></>}
    </Row>)}</Rows>
    {!keys.length && <Moment compact label={t('trigger.library.empty.title')} title={t('trigger.library.empty.title')} sentence={t('trigger.library.empty.hint')} />}   {/* TASTE-521 */}
    <Inline><Button autoFocus={!keys.length} onClick={onClose}>{t('action.close.action')}</Button></Inline>
  </div>
}
