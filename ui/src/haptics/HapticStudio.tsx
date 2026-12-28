// CFG-HAPTIC · Workshop 「音圈」工作台 (work.md §4): one cue on the bench, drawn as curves — how strong over time
// (amplitude points, each segment bent), how fast over time (frequency points), the timbre as eight harmonic bands, noise
// and side. Pick a point, move it; 0.3 s after the last change the controller plays the cue, so the hand feels each
// change. △ plays it again. Name it and save it into `haptics.cues`; where it is used is set elsewhere (设置 → 手柄).
// Cues the bench cannot draw (built-in ones, layered or imported ones) can be tried and deleted here, not edited.
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Play, Save, Square, Undo2 } from 'lucide-react'
import type { BridgeClient } from '../bridge'
import type { Catalog, CueDefinition, Envelope, EventSetting, Material, Rendered } from '../contracts/haptics'
import type { WorkshopContext } from '../workshop/registry'
import { ActionRow, AddButton, Button, Card, DeleteButton, FieldError, Hint, IconButton, Inline, Notice, Row, Rows, Segmented, Select, SettingsColumn, SlabPanel, Slider, TextField } from '../blocks'
import { unsavedQuestion } from '../workshop/unsaved'
import { useShown } from '../lights/model'
import { settingValue } from '../settings/SettingRows'
import { haptic, hapticEvent } from './bridge'
import { describe, Lane, span, type LaneActions, type LaneMode } from './Envelope'
import { addPoint, begin, canRemove, commit, cueNameProblem, cueOf, envelopeOf, freeName, harmonicCount, insertAt, maxPoints, nudgeTime,
  cueName, nudgeValue, removePoint, seconds, setHarmonic, setPoint, shapeOf, shapes, silentTimbre, stored, timeStep, undo, type Curve, type History } from './model'
import type { Voicing } from './protocol'
import { template, templates } from './templates'
import './haptics.css'
import { t } from '../i18n'

const failure = (value: unknown) => value instanceof Error ? value.message : String(value)
const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
type Props = Pick<WorkshopContext, 'model' | 'intent' | 'emit' | 'done' | 'changed'> & { client: BridgeClient }
/** How long after the last change the controller plays the cue. */
export const settleMS = 300

/** The user's cues, materials, events and voicing as the configuration has them now. */
export function useHapticsConfig(model: WorkshopContext['model']) {
  const config = model.fullDraft ?? model.draft ?? model.envelope?.config
  // Stable while the configuration is: the page renders from these and re-renders the cue when they change.
  return useMemo(() => ({
    cues: (settingValue(config, 'haptics.cues') ?? {}) as Record<string, CueDefinition>,
    materials: (settingValue(config, 'haptics.materials') ?? {}) as Record<string, Material>,
    events: (settingValue(config, 'haptics.events') ?? {}) as Record<string, EventSetting>,
    voicing: settingValue(config, 'haptics.voicing') as Partial<Voicing> | undefined,
  }), [config])
}

export function useCatalog(client: BridgeClient): [Catalog | null, string | null] {
  const [catalog, setCatalog] = useState<Catalog | null>(null)
  const [error, setError] = useState<string | null>(null)
  useEffect(() => {
    let live = true
    haptic(client, 'hapticCatalog', {}).then(result => {
      if (!live) return
      if (Array.isArray(result?.cues) && Array.isArray(result?.events)) setCatalog(result); else setError(t('haptics.studio.old.error'))
    }, value => { if (live) setError(failure(value)) })
    return () => { live = false }
  }, [client])
  return [catalog, error]
}

/** What is on the bench: a cue of yours, a built-in one (read-only), or a new one (null). */
type Source = { name: string; builtIn: boolean } | null

export function HapticStudio({ model, client, intent, emit, done, changed }: Props) {
  const [catalog, catalogError] = useCatalog(client)
  const saved = useHapticsConfig(model)
  const builtIn = useMemo(() => new Map((catalog?.cues ?? []).map(cue => [cue.name, cue])), [catalog])

  const [source, setSource] = useState<Source>(null)
  const [name, setName] = useState('')
  const [history, setHistory] = useState<History>(() => begin(template('wood').envelope))
  /** Set when the bench holds a cue it cannot draw: shown as its waveform only. */
  const [fixed, setFixed] = useState<CueDefinition | null>(null)
  const [curve, setCurve] = useState<Curve>('amp')
  const [point, setPointIndex] = useState(1)
  /** The lane being edited with the controller, and how (Envelope.tsx). */
  const [mode, setMode] = useState<{ lane: Curve; mode: Exclude<LaneMode, 'idle'> } | null>(null)
  /** Where a grabbed point was, for ○. */
  const grabFrom = useRef<Envelope | null>(null)
  const [rendered, setRendered] = useState<Rendered | null>(null)
  const [message, setMessage] = useState<{ text: string; error?: boolean } | null>(null)
  const [busy, setBusy] = useState(false)
  // TB-01: what the bench opened (or last saved); null until the first cue is opened (the catalog is not back yet), and
  // nothing is unsaved before there is something to compare with.
  const [baseline, setBaseline] = useState<{ name: string; envelope: Envelope | null } | null>(null)
  const envelope = fixed ? null : history.present
  const readOnly = !!fixed
  const modified = !readOnly && !!baseline?.envelope && (name !== baseline.name || !same(stored(history.present), stored(baseline.envelope)))
  const taken = [...builtIn.keys(), ...Object.keys(saved.cues).filter(key => key !== source?.name || source.builtIn)]
  const problem = readOnly ? null : cueNameProblem(name, taken) ?? (silentTimbre(history.present) ? t('haptics.studio.harmonics.error') : null)
  useEffect(() => { changed(modified); return () => changed(false) }, [modified, changed])
  // ST-12: turning to another tool drops the play still waiting to settle; one already sounding is replaced by the page turn's cue
  // (the controller has one voice-coil slot), so nothing of this bench plays over another page.
  const root = useRef<HTMLDivElement>(null)
  const leave = useCallback((shown: boolean) => { if (!shown) played.current = false }, [])
  useShown(root, leave)
  // Without a catalog nothing is opened: the starting cue is the baseline, so edits to it still count.
  useEffect(() => { if (catalogError) setBaseline(old => old ?? { name: '', envelope: history.present }) }, [catalogError]) // eslint-disable-line react-hooks/exhaustive-deps

  const library = useMemo(() => ({ materials: saved.materials, ...(saved.voicing ? { voicing: saved.voicing } : {}) }), [saved.materials, saved.voicing])
  const request = useMemo(() => fixed ? { cue: fixed, ...library } : { cue: cueOf(history.present), ...library }, [fixed, history.present, library])

  // After the last change: one undo step, and the controller plays the cue (the picture redraws from the same render).
  const played = useRef(false), editedFrom = useRef<Envelope | null>(null)
  useEffect(() => {
    let live = true
    const timer = window.setTimeout(() => {
      const play = played.current
      played.current = false
      if (editedFrom.current) { const from = editedFrom.current; editedFrom.current = null; setHistory(h => commit(h, from)) }
      const call = play ? haptic(client, 'hapticPreview', request) : haptic(client, 'hapticRender', request)
      call.then(result => { if (live) setRendered(result) },
        value => { if (live) { setRendered(null); setMessage({ text: failure(value), error: true }) } })
    }, settleMS)
    return () => { live = false; window.clearTimeout(timer) }
  }, [client, request])

  /** A change to the curves, played once things settle. */
  const edit = (next: Envelope) => {
    if (readOnly) return
    if (!editedFrom.current) editedFrom.current = history.present
    played.current = true
    setHistory(h => ({ ...h, present: next }))
  }
  const open = useCallback((next: Source, definition: CueDefinition | null, envelopeValue: Envelope | null, newName: string, play = true) => {
    const drawable = envelopeValue ?? envelopeOf(definition)
    setSource(next); setName(newName); setMessage(null); setCurve('amp'); setPointIndex(1); setMode(null)
    setFixed(drawable ? null : definition)
    const start = drawable ?? template('wood').envelope
    setHistory(begin(start)); setBaseline({ name: newName, envelope: drawable ? start : null })
    editedFrom.current = null; played.current = play
  }, [])
  const current = source ? `${source.builtIn ? 'built' : 'mine'}:${source.name}` : 'new:'
  const allNames = () => [...builtIn.keys(), ...Object.keys(saved.cues)]
  /** ST-12: opening something else over unsaved work asks first, as the voice editor does. */
  const mayLeave = async () => !modified || await model.confirmDiscard(unsavedQuestion([t('workshop.tool.haptic.name')]))
  const discard = () => {
    if (!baseline?.envelope) return
    editedFrom.current = null; played.current = false
    setHistory(begin(baseline.envelope)); setName(baseline.name); setPointIndex(1); setCurve('amp'); setMode(null); setMessage(null); emit('undo')
  }
  const fromTemplate = async (id: string) => {
    if (!id || !await mayLeave()) return
    const t = template(id)
    open(null, null, t.envelope, freeName(intent?.name ?? t.id, allNames()))
    emit('open')
  }

  // Opened for something (the event table's 「在 Workshop 里编辑」): a cue of yours opens; anything else starts a new one.
  const opened = useRef(false)
  useEffect(() => {
    if (opened.current || !catalog) return
    opened.current = true
    const wanted = intent?.open
    if (wanted && saved.cues[wanted] && envelopeOf(saved.cues[wanted])) open({ name: wanted, builtIn: false }, saved.cues[wanted], null, wanted, false)
    else open(null, null, template('wood').envelope, freeName(intent?.name ?? 'wood', allNames()), false)
  }, [catalog]) // eslint-disable-line react-hooks/exhaustive-deps

  const pick = async (value: string) => {
    if (value === current || !await mayLeave()) return
    const [kind, key] = value.split(':')
    if (kind === 'mine' && saved.cues[key]) { open({ name: key, builtIn: false }, saved.cues[key], null, key); emit('open') }
    if (kind === 'built' && builtIn.get(key)?.copy) { open({ name: key, builtIn: true }, builtIn.get(key)!.copy, null, key); emit('open') }
  }
  const write = async (path: string, value: unknown) => {
    if (!await model.applyParameter(path, value)) throw new Error(model.error?.message ?? t('settings.rejected.error'))
  }
  const save = async () => {
    if (readOnly || problem || busy) return
    setBusy(true); setMessage(null)
    try {
      const cues = { ...saved.cues }
      const renamed = source && !source.builtIn && source.name !== name ? source.name : null
      const label = saved.cues[renamed ?? name]?.label
      if (renamed) delete cues[renamed]
      cues[name] = cueOf(history.present, label)
      await write('haptics.cues', cues)
      if (renamed) {
        const events = Object.fromEntries(Object.entries(saved.events).map(([event, setting]) => [event, setting.cue === renamed ? { ...setting, cue: name } : setting]))
        if (!same(events, saved.events)) await write('haptics.events', events)
      }
      setSource({ name, builtIn: false }); setBaseline({ name, envelope: history.present })
      emit('saved'); setMessage({ text: t('haptics.studio.saved.status', { name }) })
      if (intent) await done({ path: name, seconds: seconds(history.present) })
    } catch (value) { emit('save-failed'); setMessage({ text: failure(value), error: true }) } finally { setBusy(false) }
  }
  const remove = async () => {
    if (!source || source.builtIn || busy) return
    setBusy(true)
    try {
      const cues = { ...saved.cues }; delete cues[source.name]
      const events = Object.fromEntries(Object.entries(saved.events).flatMap(([event, setting]) => {
        if (setting.cue !== source.name) return [[event, setting]]
        const rest = { ...setting }; delete rest.cue
        return Object.keys(rest).length ? [[event, rest]] : []
      }))
      if (!same(events, saved.events)) await write('haptics.events', events)
      await write('haptics.cues', cues)
      emit('remove')
      open(null, null, template('wood').envelope, freeName('wood', [...builtIn.keys(), ...Object.keys(cues)]), false)
      setMessage({ text: t('haptics.studio.deleted.status', { name: source.name }) })
    } catch (value) { setMessage({ text: failure(value), error: true }) } finally { setBusy(false) }
  }
  const preview = async () => {
    try {
      const result = await haptic(client, 'hapticPreview', request)
      // No `workshop-play` cue here: the controller has one voice-coil slot, and the cue itself is the feedback.
      setRendered(result)
      setMessage(result.played ? null : { text: t('haptics.studio.silent.error'), error: true })
    } catch (value) { setMessage({ text: failure(value), error: true }) }
  }
  const stop = () => { void haptic(client, 'hapticStop', {}).catch(() => undefined); emit('stop') }

  if (catalogError) return <div ref={root}><SettingsColumn><Notice tone="error">{t('haptics.studio.load.error', { reason: catalogError })}</Notice></SettingsColumn></div>
  if (!catalog) return <div ref={root}><SettingsColumn><Hint>{t('haptics.studio.loading.status')}</Hint></SettingsColumn></div>

  const e = history.present
  const list = curve === 'amp' ? e.amp : e.freq
  const index = Math.min(point, list.length - 1)
  const view = span(envelope, rendered)
  const harmonics = Array.from({ length: harmonicCount }, (_, i) => (e.harmonics ?? [1])[i] ?? 0)
  const shape = curve === 'amp' && index > 0 ? shapeOf(e.amp[index].bend) : null

  /** What a lane does with its keys and the mouse (Envelope.tsx); the lane being edited is the picked curve. */
  const laneActions = (lane: Curve): LaneActions => ({
    mode: (next, restore) => {
      if (next === 'grab') grabFrom.current = e
      if (restore && grabFrom.current) edit(grabFrom.current)
      if (next !== 'grab') grabFrom.current = null
      if (next !== 'idle' && lane !== curve) { setCurve(lane); setPointIndex(lane === 'amp' ? 1 : 0) }
      setMode(next === 'idle' ? null : { lane, mode: next })
      emit('select')
    },
    select: next => {
      const count = (lane === 'amp' ? e.amp : e.freq).length, clamped = Math.max(0, Math.min(count - 1, next))
      if (lane !== curve) setCurve(lane)
      if (lane === curve && clamped === index) return   // the end of the curve: nothing to pick
      setPointIndex(clamped); emit('select')
    },
    value: direction => { edit(nudgeValue(e, lane, index, direction)); hapticEvent(client, 'nudge') },
    time: direction => { edit(nudgeTime(e, lane, index, direction, timeStep(view))); hapticEvent(client, 'nudge') },
    add: () => addHere(lane, index),
    remove: () => removeHere(lane, index),
    drag: (i, t, value) => edit(setPoint(e, lane, i, lane === 'amp' ? { t, v: value } : { t, hz: value })),
    dragEnd: () => undefined,
    insert: t => { const added = insertAt(e, lane, t); if (!added) return; edit(added[0]); setCurve(lane); setPointIndex(added[1]); hapticEvent(client, 'layer') },
  })
  const addHere = (lane: Curve, at: number) => {
    const added = addPoint(e, lane, at); if (!added) { hapticEvent(client, 'too-long'); return }
    edit(added[0]); setCurve(lane); setPointIndex(added[1]); hapticEvent(client, 'layer')
  }
  const removeHere = (lane: Curve, at: number) => {
    if (!canRemove(e, lane)) { hapticEvent(client, 'too-long'); return }   // the refusal cue
    edit(removePoint(e, lane, at)); setCurve(lane); setPointIndex(Math.max(0, at - 1)); emit('remove')
  }
  const laneMode = (lane: Curve): LaneMode => mode?.lane === lane ? mode.mode : 'idle'
  const fixed2 = (value: number) => value.toFixed(2)
  // A slider applies while it is dragged (the cue plays once things settle).
  const harmonic = (h: number, i: number) => <Row key={i} title={t('haptics.studio.harmonic.label', { index: i + 1 })}>
    <Slider label={t('haptics.studio.harmonic.label', { index: i + 1 })} value={h} min={0} max={1} step={0.05} format={fixed2}
      live onCommit={next => edit(setHarmonic(e, i, next))} />
  </Row>
  const length = (envelope ? seconds(envelope) : rendered?.seconds ?? 0).toFixed(2)
  // ST-12 (STAGE 编辑画布): the two lanes are the canvas (the waveform); beside it the picked point and the timbre (the
  // material); under it which cue and its name, then the one row of actions: give up, stop, play, save.
  return <div ref={root}><SlabPanel canvas label={t('workshop.tool.haptic.name')} title={source ? name || source.name : name || t('haptics.studio.new.name')}
    reading={t('unit.secondsValue.label', { value: length })}
    hint={readOnly ? t(source && !source.builtIn ? 'haptics.studio.readOnlyMine.hint' : 'haptics.studio.readOnly.hint')
      : <span className="haptic-point-info" role="status">{t('haptics.studio.point.status', { curve: t(curve === 'amp' ? 'haptics.curve.gain.name' : 'haptics.curve.pitch.name'), index: index + 1, count: list.length, point: describe(curve, e, index) })}</span>}
    foot={<>
      <Inline>
        <Select label={t('haptics.studio.open.label')} value={current} onValueChange={value => void pick(value)} disabled={busy}>
          <option value="new:">{source ? t('haptics.studio.new.name') : t('haptics.studio.newNamed.name', { name })}</option>
          {Object.keys(saved.cues).sort().map(key => <option key={key} value={`mine:${key}`}>{t(envelopeOf(saved.cues[key]) ? 'haptics.events.mine.name' : 'haptics.studio.mineReadOnly.name', { name: saved.cues[key].label ?? key })}</option>)}
          {catalog.cues.filter(entry => entry.copy).map(entry => <option key={entry.name} value={`built:${entry.name}`}>{t('haptics.studio.builtIn.name', { name: entry.label ? t('trigger.library.entry.label', { label: entry.label, key: entry.name }) : cueName(entry.name) })}</option>)}
        </Select>
        <Select label={t('haptics.studio.template.label')} value="" onValueChange={id => void fromTemplate(id)} disabled={busy}>
          <option value="">{t('haptics.studio.template.placeholder.label')}</option>
          {templates.map(t => <option key={t.id} value={t.id}>{t.label}</option>)}
        </Select>
        {/* Live: the save button waits for a usable name. */}
        {!readOnly && <TextField live label={t('haptics.studio.name.label')} value={name} placeholder={t('haptics.studio.name.hint')} width="14em" onCommit={next => setName(next.trim())} />}
        {!readOnly && <IconButton label={t('undo.action')} icon={<Undo2 size={14} aria-hidden="true" />} disabled={!history.past.length} onClick={() => { played.current = true; setHistory(undo); emit('undo') }} />}
        {source && !source.builtIn && <DeleteButton label={t('haptics.studio.delete.label', { name: source.name })} disabled={busy} onClick={() => void remove()} />}
      </Inline>
      {!readOnly && problem && <FieldError>{problem}</FieldError>}
      {message && <Notice tone={message.error ? 'error' : undefined}>{message.text}</Notice>}
      <ActionRow spread>
        <Button size="default" disabled={busy || !modified} onClick={discard}>{t('workshop.discard.action')}</Button>
        <IconButton label={t('haptics.studio.stop.action')} icon={<Square size={14} aria-hidden="true" />} onClick={stop} />
        <Button kind={readOnly ? 'primary' : 'secondary'} size="default" data-pad-primary="" disabled={busy} icon={<Play size={14} aria-hidden="true" />} onClick={() => void preview()}>{t('haptics.studio.play.action')}</Button>
        {!readOnly && <Button kind="primary" size="default" disabled={busy || !!problem || (!modified && !intent)} icon={<Save size={14} aria-hidden="true" />} onClick={() => void save()}>{intent ? t('haptics.studio.saveBack.action') : t('action.save.action')}</Button>}
      </ActionRow>
    </>}
    side={readOnly ? undefined : <>
      <Card title={t('haptics.studio.point.label')} actions={<>
        <AddButton disabled={list.length >= maxPoints} onClick={() => addHere(curve, index)}>{t('edit.add.action')}</AddButton>
        <DeleteButton label={t('haptics.studio.point.delete.label')} disabled={!canRemove(e, curve)} onClick={() => removeHere(curve, index)} />
      </>}>
        {shape && <Segmented label={t('haptics.studio.segment.label')} value={shape} options={shapes.map(option => ({ value: option.id, label: option.label }))}
          onChange={next => { edit(setPoint(e, 'amp', index, { bend: shapes.find(option => option.id === next)!.bend })); emit('select') }} />}
      </Card>
      <Card title={t('haptics.studio.timbre.label')} hint={t('haptics.studio.timbre.title')}>
        {/* The bands as a picture; the sliders under it set them. */}
        <div className="haptic-harmonics" aria-hidden="true">
          {harmonics.map((h, i) => <span key={i} className="haptic-harmonic">
            <span className="haptic-harmonic-well"><span className="haptic-harmonic-bar" style={{ height: `${h * 100}%` }} /></span>
            <small>{i + 1}×</small>
          </span>)}
        </div>
        <Rows>
          {harmonics.map((h, i) => harmonic(h, i))}
          <Row title={t('haptics.studio.noise.label')}><Slider label={t('haptics.studio.noise.label')} value={e.noise ?? 0} min={0} max={1} step={0.05} format={fixed2}
            live onCommit={noise => edit({ ...e, noise })} /></Row>
          <Row title={t('haptics.studio.pan.label')}><Slider label={t('haptics.studio.pan.label')} value={e.pan ?? 0} min={-1} max={1} step={0.1} format={value => value.toFixed(1)}
            live onCommit={pan => edit({ ...e, pan })} /></Row>
        </Rows>
      </Card>
    </>}>
    <div className="haptic-lanes" data-single={readOnly || undefined}>
      <Lane curve="amp" envelope={envelope} rendered={rendered} view={view} selected={curve === 'amp' && !readOnly ? index : -1}
        mode={laneMode('amp')} readOnly={readOnly} actions={laneActions('amp')} />
      {!readOnly && <Lane curve="freq" envelope={envelope} view={view} selected={curve === 'freq' ? index : -1}
        mode={laneMode('freq')} actions={laneActions('freq')} />}
    </div>
  </SlabPanel></div>
}
