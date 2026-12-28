// 提醒页：和闹钟软件一样，进来先看到全部提醒，一条提醒只占一行（UI-0.6.1；之前按时刻平铺，每半小时一次的提醒会占满一页）。
// Every row says what the reminder is and when it rings (days, times or interval, hours) and carries its own switch. The
// slab beside the list shows the next one due until a row is opened; then it is that reminder's settings, every change
// applied at once, with 试听, 完成 and the bin pinned under them. Any number of voices per reminder, played 乱序 or 轮播.
// The list is written whole (`reminders.items`); the App checks every field. A voice is made in Workshop: 「新建语音」 goes
// there and the saved voice comes back as one more voice of this reminder.
// The page is the shared 左清单右详情 (`ListDetail`) and every control is a shared block; nothing is styled here. The settings
// stand on the slab itself: no box of another colour around them, and none for the name (the pencil edits it in place).
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { ArrowDown, ArrowUp, Pause, Play, Plus, RotateCcw, Volume2, Wand2, X } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { blankReminder, maxReminders, maxVoices, nameLength, ruleKind, stored, weekdays, withVoice, type ReminderEntry, type ReminderItem, type ReminderRule, type ReminderRuleKind, type ReminderStatus, type VoiceOrder } from '../contracts/reminders'
import type { VoiceEntry } from '../contracts/workshop'
import { settingValue } from '../settings/SettingRows'
import { stateDefaults } from '../lights/model'
import { useBridge, workshop } from '../workshop/bridge'
import { useOpenWorkshop } from '../workshop/navigation'
import { ActionRow, AmountRow, Button, DeleteButton, FieldError, Hint, IconButton, Inline, ListDetail, Notice, OpenRow, RareRows, Row, Rows, Segmented, Select, SlabPanel, Switch, TimeWheel, timetableSlab, useSlab } from '../blocks'
import { freeVoiceName } from '../reminders/bindVoice'
import { dayOffset, nextRing } from '../reminders/timetable'
import { t } from '../i18n'

const sources: Record<string, string> = { kokoro: t('reminders.source.kokoro.status'), placeholder: t('reminders.source.placeholder.status'), missing: t('reminders.source.missing.status') }
const builtinNames: Record<string, string> = { stand: t('reminders.builtin.stand.name'), water: t('reminders.builtin.water.name'), 'battery-low': t('reminders.builtin.battery-low.name'), 'battery-critical': t('reminders.builtin.battery-critical.name') }
const ruleNames: Record<ReminderRuleKind, string> = { every: t('reminders.kind.every.name'), at: t('reminders.kind.at.name'), after: t('reminders.kind.after.name'), battery: t('reminders.kind.battery.name') }
const orders: Record<VoiceOrder, string> = { shuffle: t('reminders.order.shuffle.name'), rotate: t('reminders.order.rotate.name') }

/** 从零点起的分钟数，显示成钟点（开工、下班也用它）。 */
export const clock = (value: number) => `${Math.floor(value / 60)}:${String(value % 60).padStart(2, '0')}`
const time = (iso: string) => { const d = new Date(iso); return clock(d.getHours() * 60 + d.getMinutes()) }
const countdown = (seconds: number) => `${Math.floor(seconds / 60)}:${String(Math.round(seconds % 60)).padStart(2, '0')}`

/** How many times of day a row spells out before it says how many there are. */
const timesShown = 3
const everyDay = 7
/** 每天 / 工作日 / 周末 / 周一、周三. */
function daysText(days: number[]): string {
  const on = [...days].sort()
  if (on.length === everyDay) return t('reminders.days.every.name')
  if (on.join() === '1,2,3,4,5') return t('reminders.days.weekdays.name')
  if (on.join() === '6,7') return t('reminders.days.weekend.name')
  return on.map(day => t('reminders.day.label', { day: weekdays[day - 1] })).join(t('list.separator.label'))
}
/** The rule's own figure: 每 30 分钟, 10:00、16:00, 计时 25 分钟, 电量 ≤ 20%. */
function ruleText(rule: ReminderRule): string {
  if ('every' in rule) return rule.every % 60 === 0 ? t('reminders.rule.everyHours.status', { hours: rule.every / 60 }) : t('reminders.rule.every.status', { minutes: rule.every })
  if ('at' in rule) {
    const times = rule.at.slice(0, timesShown).join(t('list.separator.label'))
    return rule.at.length > timesShown ? t('reminders.rule.atMore.status', { times, count: rule.at.length }) : times
  }
  if ('after' in rule) return t('reminders.rule.after.status', { minutes: rule.after })
  return t('reminders.glance.battery.status', { level: rule.battery })
}
const timerText = (timer: NonNullable<ReminderEntry['timer']>) => t(timer.running ? 'reminders.timer.left.status' : 'reminders.timer.paused.status', { time: countdown(timer.remaining) })
/** The row's quiet line: everything that decides when it rings, on or off alike (its switch says which). */
function summary(item: ReminderEntry): string {
  const { rule, window } = item
  if ('battery' in rule) return ruleText(rule)
  if ('after' in rule) return [ruleText(rule), item.enabled && item.timer && timerText(item.timer)].filter(Boolean).join(' · ')
  const from = minutesOf(window.start), to = minutesOf(window.end), always = 'every' in rule && item.days.length === everyDay
  // The hours only where they matter: they thin out an interval, and silence a time of day that falls outside them.
  const hours = 'every' in rule ? from > 0 || to < 1440 : rule.at.some(at => minutesOf(at) < from || minutesOf(at) >= to)
  return [!always && daysText(item.days), ruleText(rule), hours && `${window.start}–${window.end}`].filter(Boolean).join(' · ')
}
function status(item: ReminderEntry, now: number): string {
  if (!item.enabled) return t('reminders.off.status')
  const parts: string[] = []
  if (item.next) parts.push(nextOn(item.next, now))
  if (item.lastSlot) parts.push(item.lastSlot.skipped ? t('reminders.last.skipped.status', { time: time(item.lastSlot.at), reason: item.lastSlot.skipped }) : t('reminders.last.done.status', { time: time(item.lastSlot.at) }))
  return parts.join(' · ')
}
export const voiceLabel = (voice: string | null) => !voice ? t('reminders.voice.none.name') : voice.startsWith('builtin:') ? t('reminders.voice.builtin.name', { name: builtinNames[voice.slice(8)] ?? voice.slice(8) })
  : voice.split('/').pop()!.replace(/\.wav$/, '')

/** A rule of another kind, carrying over what it can. */
function changeKind(rule: ReminderRule, kind: ReminderRuleKind): ReminderRule {
  const minutes = 'every' in rule ? rule.every : 'after' in rule ? rule.after : 30
  switch (kind) {
  case 'every': return { every: minutes }
  case 'at': return { at: ['12:00'] }
  case 'after': return { after: Math.min(minutes, 600) }
  case 'battery': return { battery: 20, rearm: 30 }
  }
}

/** "HH:MM" ↔ minutes after midnight (24:00 is 1440). */
const minutesOf = (text: string) => { const [h, m] = text.split(':').map(Number); return (h || 0) * 60 + (m || 0) }
const hhmm = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`

/** The rule's own figure, edited in place: the interval and the timer as a wheel of hours · minutes, each time of day as a
 *  wheel (REMIND-WHEEL: rolled like a phone's alarm, nothing typed). The battery kind has rows of its own (`BatteryRows`). */
function RuleFigure({ item, set }: { item: ReminderEntry; set: (rule: ReminderRule) => void }) {
  const rule = item.rule
  if ('every' in rule) return <Inline>{t('reminders.every.before.label')}<TimeWheel span label={t('reminders.every.minutes.label', { name: item.name })} min={1} max={1440}
    value={rule.every} onCommit={every => set({ every })} /></Inline>
  if ('at' in rule) return <Inline>
    {rule.at.map((at, i) => <Inline key={`${i}-${at}`}>
      <TimeWheel label={t('reminders.at.label', { name: item.name, index: i + 1 })} value={minutesOf(at)}
        onCommit={minutes => set({ at: rule.at.map((old, j) => j === i ? hhmm(minutes) : old) })} />
      {rule.at.length > 1 && <IconButton label={t('reminders.at.remove.label', { time: at })} icon={<X size={14} aria-hidden="true" />}
        onClick={() => set({ at: rule.at.filter((_, j) => j !== i) })} />}
    </Inline>)}
    {rule.at.length < 12 && <IconButton label={t('reminders.at.add.label', { name: item.name })} icon={<Plus size={16} aria-hidden="true" />}
      onClick={() => set({ at: [...rule.at, nextFree(rule.at)] })} />}
  </Inline>
  if ('after' in rule) return <Inline>{t('reminders.after.before.label')}<TimeWheel span label={t('reminders.after.minutes.label', { name: item.name })} min={1} max={600}
    value={rule.after} onCommit={after => set({ ...rule, after })} /></Inline>
  return null
}
/** The battery kind's own rows: the level it rings at, and the one that arms it again (always above the first). */
function BatteryRows({ rule, set }: { rule: Extract<ReminderRule, { battery: number }>; set: (rule: ReminderRule) => void }) {
  return <>
    <AmountRow title={t('reminders.battery.level.label')} unit="%" min={1} max={99} step={1} value={rule.battery}
      onCommit={battery => { if (battery !== undefined) set({ ...rule, battery, ...(rule.rearm !== undefined && rule.rearm <= battery ? { rearm: battery + 1 } : {}) }) }} />
    <AmountRow optional title={t('reminders.battery.rearm.label')} unit="%" min={rule.battery + 1} max={100} step={1} value={rule.rearm}
      onCommit={rearm => { const { rearm: _, ...rest } = rule; set(rearm === undefined ? rest : { ...rest, rearm }) }} />
  </>
}
/** The first whole hour after the last time that is not taken yet. */
function nextFree(times: string[]): string {
  const last = Math.max(...times.map(text => Number(text.slice(0, 2)) || 0))
  for (let h = 1; h < 24; h++) { const at = `${String((last + h) % 24).padStart(2, '0')}:00`; if (!times.includes(at)) return at }
  return '00:30'
}

/** ST-09 (STAGE 时间表): the slab from the window's left behind the open item; the list on the paper to its right. */
export const remindersSlab = timetableSlab()
/** The list's last row: the settings every alarm shares (gap, lead, volume). `returnToReminder` opens it like a reminder. */
export const generalReminders = 'general'
const general = generalReminders

/** ST-09 → ST-11: the reminder to open when the page mounts again (back from Workshop). */
let reopen: { id: string; to?: ReturnTo } | null = null
/** ST-11: which control of the reminder gets the focus: a voice's switch (just added), or the button that led to Workshop. */
export type ReturnTo = { voice: string } | { edit: string } | 'new'
/** The return point: the next time the 提醒 page mounts it opens reminder `id` (since deleted: none is open).
 *  `to`: and the focus goes there (only a way back from Workshop gives it; turning pages leaves the focus where it is). */
export function returnToReminder(id: string, to?: ReturnTo) { reopen = { id, to } }
/** Test only. */
export const forgetReturn = () => { reopen = null }

/** Now, moved on every half minute: what is past is no longer next, 「N 分钟后」 counts down. */
function useNow(step = 30_000): number {
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { const timer = setInterval(() => setNow(Date.now()), step); return () => clearInterval(timer) }, [step])
  return now
}
const hhmmAt = (ms: number) => { const d = new Date(ms); return hhmm(d.getHours() * 60 + d.getMinutes()) }
const dayName = (offset: number, ms: number) => offset === 0 ? t('reminders.day.today.title') : offset === 1 ? t('reminders.day.tomorrow.title') : t('reminders.day.label', { day: weekdays[(new Date(ms).getDay() + 6) % 7] })
const fromNow = (ms: number, now: number) => {
  const minutes = Math.max(1, Math.ceil((ms - now) / 60_000))
  if (minutes >= 24 * 60) return null
  return minutes < 60 ? t('reminders.in.minutes.status', { minutes }) : t('reminders.in.hours.status', { hours: Math.floor(minutes / 60), minutes: minutes % 60 })
}
/** A rule's known next time, with its day when it is not today. */
const nextOn = (iso: string, now: number) => { const ms = Date.parse(iso), offset = dayOffset(ms, now)
  return offset === 0 ? t('reminders.next.status', { time: hhmmAt(ms) }) : t('reminders.next.day.status', { day: dayName(offset, ms), time: hhmmAt(ms) }) }
/** The rule's own big figure when no instance is open: its next time, its timer, its battery level; nothing when unknown. */
function ruleReading(item: ReminderEntry): string | null {
  if (!item.enabled) return null
  if (item.timer) return countdown(item.timer.remaining)
  if ('battery' in item.rule) return t('reminders.reading.battery.status', { level: item.rule.battery })
  return item.next ? hhmmAt(Date.parse(item.next)) : null
}

/**
 * The 提醒 page: the list of reminders on the paper, one row each in the stored order, then 通用; on the slab the next
 * one due and 添加提醒, or what a row opened. A row's switch turns the reminder on or off without opening it (the controller:
 * Options on the row). There is no way to handle one time only (the App has no one-off schedule, so none is offered).
 */
export function RemindersPanel({ model, general: shared }: { model: DSControlModel; general?: ReactNode }) {
  useSlab(remindersSlab)
  const snapshot = model.snapshot?.reminders as ReminderStatus | undefined
  return snapshot?.items ? <Reminders model={model} snapshot={snapshot} shared={shared} /> : <>{shared}</>
}

function Reminders({ model, snapshot, shared }: { model: DSControlModel; snapshot: ReminderStatus; shared?: ReactNode }) {
  const client = useBridge(), openWorkshop = useOpenWorkshop()
  const now = useNow()
  // Read while rendering, used up in the effect below: StrictMode renders twice, and the second must see it too.
  const [back] = useState(() => reopen)
  const [chosen, setChosen] = useState<string | null>(back?.id ?? null)
  const root = useRef<HTMLElement>(null), detail = useRef<HTMLDivElement>(null)
  /** Where the focus goes once the page shows what was just opened or closed: into the detail, or to a row of the list. */
  const [move, setMove] = useState<{ to: 'detail' } | { to: 'row'; id: string } | null>(null)
  const [reply, setReply] = useState<ReminderStatus | null>(null)
  const [assets, setAssets] = useState<VoiceEntry[]>([])
  const [problem, setProblem] = useState<string | null>(null)
  useEffect(() => { setReply(null) }, [snapshot])
  useEffect(() => {
    if (client.isActive) void workshop(client, 'workshopList', {}).then(result => setAssets(result.voices)).catch(() => undefined)
  }, [client])
  const current = reply ?? snapshot
  // What the list is: the configuration's (just written, so edits show at once), else the four from the old settings.
  const configured = settingValue(model.fullDraft ?? model.draft, 'reminders.items') as ReminderItem[] | undefined
  const runtime = new Map(current.items.map(item => [item.id, item]))
  const items: ReminderEntry[] = (configured ?? current.items).map(item => ({ ...runtime.get(item.id), ...item, label: item.name } as ReminderEntry))
  // ST-11: back from Workshop. The control it names, else (the reminder or the voice is gone) its row, or the list's first.
  useEffect(() => {
    reopen = null
    if (!back?.to) return
    const to = back.to, name = items.find(item => item.id === back.id)?.name ?? ''
    const label = to === 'new' ? t('reminders.voice.new.label', { name }) : 'voice' in to ? t('reminders.voice.switch.label', { name: voiceLabel(to.voice) }) : t('reminders.voice.edit.label', { name: voiceLabel(to.edit) })
    const open = detail.current?.querySelector<HTMLElement>('[data-reminder]')
    const control = open?.dataset.reminder === back.id ? [...open.querySelectorAll<HTMLElement>('[aria-label]')].find(element => element.getAttribute('aria-label') === label) : null
    const list = root.current?.querySelector<HTMLElement>('[data-pad-list]')
    const target = control ?? list?.querySelector<HTMLElement>('[aria-current="true"]') ?? list?.querySelector<HTMLElement>('[role="button"]')
    target?.focus({ preventScroll: true })
    // Scrolled to once the panel has its height (it is measured after mounting; before that there is nothing to scroll).
    const frame = requestAnimationFrame(() => requestAnimationFrame(() => { if (target && document.activeElement === target) target.scrollIntoView?.({ block: 'center' }) }))
    return () => cancelAnimationFrame(frame)
  }, []) // eslint-disable-line react-hooks/exhaustive-deps -- once, on the way back
  const next = nextRing(configured ?? current.items, current, now)
  const write = (next: ReminderItem[]) => void model.applyParameter('reminders.items', next.map(stored))
  const update = (index: number, patch: Partial<ReminderItem>) => write(items.map((item, i) => i === index ? { ...stored(item), ...patch } : stored(item)))
  const reorder = (index: number, to: number) => { const next = items.map(stored); next.splice(to, 0, next.splice(index, 1)[0]); write(next) }
  const errors = model.fields.filter(item => item.path.startsWith('$.reminders.items'))
  const request = async (type: 'testReminder' | 'reminderTimer', payload: object) => {
    try { setReply(await client.request<ReminderStatus>(type, payload)); setProblem(null) }
    catch (error) { setProblem(error instanceof Error ? error.message : String(error)) }
  }
  const cues = current.cues?.length ? current.cues : ['reminder-custom']
  const lights = stateDefaults(model)
  const library = [...(current.builtinVoices ?? []).map(name => `builtin:${name}`), ...assets.map(voice => voice.path)]
  // ST-11: `open` null makes a new voice under a name no other voice has; a path edits that voice of the reminder.
  const makeVoice = (item: ReminderEntry, open: string | null) => {
    returnToReminder(item.id)
    const name = open ? undefined : freeVoiceName(item.name, [...library, ...items.flatMap(other => other.voices.map(voice => voice.path))])
    openWorkshop?.({ tool: 'voice', open, name, reminderID: item.id, purpose: t('reminders.voice.workshop.hint', { name: item.name }) })
  }
  const open = (id: string) => { setChosen(id); setMove({ to: 'detail' }) }
  const close = (id: string) => { setChosen(null); setMove({ to: 'row', id }) }
  const add = () => { const fresh = blankReminder(items.map(entry => entry.id)); write([...items.map(stored), fresh]); open(fresh.id) }
  const remove = (index: number) => {
    write(items.filter((_, i) => i !== index).map(stored))
    const beside = items[index + 1] ?? items[index - 1]
    if (items[index].id === chosen) { setChosen(null); setMove(beside ? { to: 'row', id: beside.id } : { to: 'detail' }) }
  }
  const index = items.findIndex(item => item.id === chosen), item = items[index]
  // ✕ on a row: the focus goes into what it opened; 完成: back to the row.
  useEffect(() => {
    if (!move) return
    const target = move.to === 'detail' ? detail.current?.querySelector<HTMLElement>('button:not(:disabled), [tabindex="0"], input, select')
      : [...root.current?.querySelectorAll<HTMLElement>('[data-pad-list] [data-setting]') ?? []].find(row => row.dataset.setting === rowSetting(move.id))
    target?.focus({ preventScroll: true })
  }, [move, item?.id])
  const shows = chosen === general && shared ? general : item ? 'reminder' : 'next'
  const list = <>
    <Rows label={t('reminders.title')}>
      {items.map((entry, i) => <OpenRow stack bare key={entry.id} setting={rowSetting(entry.id)} title={entry.name} value={summary(entry)}
        onOpen={() => open(entry.id)} disabled={!model.active} current={entry.id === item?.id}
        toggle={{ label: t('reminders.switch.label', { name: entry.name }), checked: entry.enabled, onChange: enabled => update(i, { enabled }) }}
        options={[{ label: t(entry.enabled ? 'reminders.disable.action' : 'reminders.enable.action'), onSelect: () => update(i, { enabled: !entry.enabled }) },
          { label: t('reminders.try.action'), onSelect: () => void request('testReminder', { id: entry.id }) },
          { label: t('action.delete.action'), onSelect: () => remove(i) }]} />)}
      {shared && <OpenRow setting={rowSetting(general)} title={t('reminders.general.title')} onOpen={() => open(general)} current={shows === general} />}
    </Rows>
    {current.voice !== 'kokoro' && <Hint>{sources[current.voice] ?? current.voice}</Hint>}
  </>
  const playing = !!item && current.playing === item.id
  const foot = shows === 'reminder' && <ActionRow label={item.name}>
    <Button kind="primary" onClick={() => close(item.id)}>{t('action.done.action')}</Button>
    <Button disabled={!model.active} aria-label={t('reminders.try.label', { name: item.name })} pressed={playing}
      title={t('reminders.try.hint', { order: orders[item.order] })} icon={<Volume2 size={14} aria-hidden="true" />} onClick={() => void request('testReminder', { id: item.id })}>{t('reminders.try.action')}</Button>
    <DeleteButton label={t('reminders.delete.label', { name: item.name })} onClick={() => remove(index)} />
  </ActionRow>
  return <section ref={root} aria-label={t('app.tab.reminders.name')}>
    <ListDetail detailOn="slab" detailSide="start" list={list} detail={<div ref={detail}>
      {shows === general ? <SlabPanel title={t('reminders.general.title')} foot={<ActionRow><Button kind="primary" onClick={() => close(general)}>{t('action.done.action')}</Button></ActionRow>}>{shared}</SlabPanel> : shows === 'reminder'
        ? <AlarmPanel key={item.id} item={item} now={now} index={index} count={items.length} active={model.active}
          cues={cues} lights={lights} library={library} update={patch => update(index, patch)} move={to => reorder(index, to)}
          foot={foot} request={request} makeVoice={openWorkshop ? voice => makeVoice(item, voice) : undefined} />
        : <NextUp next={next && { name: items.find(entry => entry.id === next.id)!.name, time: next.time }} now={now}
          add={<Button kind="primary" icon={<Plus size={16} aria-hidden="true" />} disabled={!model.active || items.length >= maxReminders} onClick={add}>{t('reminders.add.action')}</Button>} />}
      {errors.map(error => <FieldError key={error.path}>{t('reminders.field.error', { path: error.path.replace('$.reminders.items', t('reminders.title')), message: error.message })}</FieldError>)}
      <Notice tone="error">{problem}</Notice>
    </div>} />
  </section>
}
/** The row of a reminder (or 通用) in the list. */
const rowSetting = (id: string) => `reminder.${id}`

/** Nothing opened: the next reminder due, whichever it is, and 添加提醒. */
function NextUp({ next, now, add }: { next: { name: string; time: number } | null; now: number; add: ReactNode }) {
  if (!next) return <SlabPanel title={t('reminders.next.none.title')} foot={add} />
  return <SlabPanel big title={next.name} reading={hhmmAt(next.time)} foot={add}
    hint={[t('reminders.next.title'), dayName(dayOffset(next.time, now), next.time), fromNow(next.time, now)].filter(Boolean).join(' · ')} />
}

/** One reminder, on the slab: its big figure (its next time), its switch, when it rings, its voices and 更多. Every change
 *  applies at once. */
function AlarmPanel({ item, now, index, count, active, cues, lights, library, update, move, foot, request, makeVoice }: {
  /** 完成, 试听 and the bin, pinned under the settings. */
  foot: ReactNode
  item: ReminderEntry; now: number; index: number; count: number; active: boolean
  cues: string[]; library: string[]
  /** The light bar's states: what it shows while the reminder rings. */
  lights: { name: string; label: string }[]
  update: (patch: Partial<ReminderItem>) => void; move: (to: number) => void
  request: (type: 'testReminder' | 'reminderTimer', payload: object) => Promise<void>
  /** To Workshop: a new voice (null), or this one of the reminder's. */
  makeVoice?: (open: string | null) => void
}) {
  const kind = ruleKind(item.rule), battery = kind === 'battery'
  const setRule = (rule: ReminderRule) => update({ rule })
  const setVoices = (voices: ReminderItem['voices']) => update({ voices })
  const addable = library.filter(path => !item.voices.some(voice => voice.path === path))
  const adding = item.voices.length < maxVoices && (addable.length > 0 || !!makeVoice)
  // R3-17: what 「更多」 folds by — the card's option rows, the rare ones included.
  const rare = (battery ? 0 : 1) + (lights.length ? 1 : 0) + 4
  const rows = 3 + (battery ? 0 : 2) + (item.timer ? 1 : 0) + 1 + item.voices.length + (adding ? 1 : 0) + rare
  return <SlabPanel big title={item.name} rename={{ label: t('reminders.name.label', { name: item.name }), maxLength: nameLength, onCommit: name => update({ name }) }} reading={ruleReading(item)} hint={status(item, now)}
    actions={<Switch label={t('reminders.switch.label', { name: item.name })} checked={item.enabled} onChange={enabled => update({ enabled })} />} foot={foot}>
    <div data-reminder={item.id} data-off={!item.enabled || undefined}>
    <Rows>
      <Row title={t('reminders.row.rule.title')}>
        <Select label={t('reminders.rule.label', { name: item.name })} value={kind} onValueChange={next => setRule(changeKind(item.rule, next as ReminderRuleKind))}>
          {(Object.keys(ruleNames) as ReminderRuleKind[]).map(key => <option key={key} value={key}>{ruleNames[key]}</option>)}</Select>
      </Row>
      {'battery' in item.rule ? <BatteryRows rule={item.rule} set={setRule} /> : <Row wide title={t('reminders.row.when.title')}>
        <RuleFigure item={item} set={setRule} />
        {'after' in item.rule && <Inline><Switch label={t('reminders.repeat.label', { name: item.name })} checked={!!item.rule.repeat}
          onChange={repeat => setRule({ after: (item.rule as { after: number }).after, ...(repeat ? { repeat } : {}) })} />{t('reminders.repeat.name')}</Inline>}
      </Row>}
      {!battery && <Row wide title={t('reminders.row.days.title')}>
        <Segmented several label={t('reminders.days.label', { name: item.name })} values={item.days} onChange={days => update({ days: days.sort() })}
          options={weekdays.map((name, i) => ({ value: i + 1, label: name, name: t('reminders.day.label', { day: name }) }))} />
      </Row>}
      {!battery && <Row wide title={t('reminders.row.window.title')}>
        <TimeWheel label={t('reminders.window.start.label', { name: item.name })} value={minutesOf(item.window.start)} onCommit={start => update({ window: { ...item.window, start: hhmm(start) } })} />–
        <TimeWheel label={t('reminders.window.end.label', { name: item.name })} max={1440} value={minutesOf(item.window.end)} onCommit={end => update({ window: { ...item.window, end: hhmm(end) } })} />
      </Row>}
      {item.timer && <Row title={t('reminders.kind.after.name')}>
        {timerText(item.timer)}
        <IconButton outlined label={item.timer.running ? t('reminders.timer.pause.label', { name: item.name }) : t('reminders.timer.start.label', { name: item.name })}
          icon={item.timer.running ? <Pause size={14} aria-hidden="true" /> : <Play size={14} aria-hidden="true" />}
          disabled={!active} onClick={() => void request('reminderTimer', { id: item.id, action: item.timer!.running ? 'pause' : 'start' })} />
        <IconButton label={t('reminders.timer.reset.label', { name: item.name })} icon={<RotateCcw size={14} aria-hidden="true" />} disabled={!active}
          onClick={() => void request('reminderTimer', { id: item.id, action: 'reset' })} />
      </Row>}
    </Rows>
    <Rows label={t('reminders.voices.label', { name: item.name })}>
      <Row title={t('reminders.row.voices.title')}>
        <Segmented label={t('reminders.order.label', { name: item.name })} value={item.order} onChange={order => update({ order })}
          options={(Object.keys(orders) as VoiceOrder[]).map(order => ({ value: order, label: orders[order] }))} />
      </Row>
      {item.voices.map((voice, v) => <Row key={voice.path} title={voiceLabel(voice.path)}>
        <Switch label={t('reminders.voice.switch.label', { name: voiceLabel(voice.path) })} checked={voice.enabled}
          onChange={enabled => setVoices(item.voices.map((old, j) => j === v ? { ...old, enabled } : old))} />
        <IconButton disabled={!active} label={t('reminders.voice.try.label', { name: voiceLabel(voice.path) })} icon={<Play size={14} aria-hidden="true" />}
          onClick={() => void request('testReminder', { id: item.id, voice: voice.path })} />
        {makeVoice && !voice.path.startsWith('builtin:') && <IconButton label={t('reminders.voice.edit.label', { name: voiceLabel(voice.path) })} icon={<Wand2 size={14} aria-hidden="true" />}
          onClick={() => makeVoice(voice.path)} />}
        <DeleteButton label={t('reminders.voice.delete.label', { name: voiceLabel(voice.path) })} onClick={() => setVoices(item.voices.filter((_, j) => j !== v))} />
      </Row>)}
      {!item.voices.some(voice => voice.enabled) && <Hint>{t('reminders.voices.none.hint')}</Hint>}
      {adding && <Row title={t('reminders.voice.add.placeholder.label')}>
        {addable.length > 0 && <Select label={t('reminders.voice.add.label', { name: item.name })} value="" onValueChange={path => { if (path) update(withVoice(stored(item), path)) }}>
          <option value="">{t('reminders.voice.add.placeholder.label')}</option>
          {addable.map(path => <option key={path} value={path}>{voiceLabel(path)}</option>)}
        </Select>}
        {makeVoice && <Button aria-label={t('reminders.voice.new.label', { name: item.name })} icon={<Wand2 size={14} aria-hidden="true" />} onClick={() => makeVoice(null)}>
          {t('reminders.voice.new.action')}</Button>}
      </Row>}
    </Rows>
    <RareRows count={rare} pageRows={rows}>
      {!battery && <AmountRow title={t('reminders.presence.label')} min={0} max={240} step={5} value={item.presenceMinutes}
        format={minutes => minutes ? t('duration.minutes.label', { count: minutes }) : t('value.off.label')} onCommit={presenceMinutes => { if (presenceMinutes !== undefined) update({ presenceMinutes }) }} />}
      <Row title={t('reminders.cue.label')}><Select label={t('reminders.cue.of.label', { name: item.name })} value={item.cue} onValueChange={cue => update({ cue })}>
        {[...new Set([item.cue, ...cues])].map(cue => <option key={cue} value={cue}>{cue}</option>)}</Select></Row>
      {lights.length > 0 && <Row title={t('reminders.light.label')}><Select label={t('reminders.light.of.label', { name: item.name })} value={item.light ?? ''} onValueChange={light => update({ light: light || null })}>
        <option value="">{t('reminders.light.none.name')}</option>
        {lights.map(light => <option key={light.name} value={light.name}>{light.label}</option>)}</Select></Row>}
      <AmountRow title={t('reminders.volume.label')} unit="%" min={0} max={100} step={5} value={item.volume} onCommit={volume => { if (volume !== undefined) update({ volume }) }} />
      <AmountRow title={t('reminders.priority.label')} min={0} max={9} step={1} value={item.priority} onCommit={priority => { if (priority !== undefined) update({ priority }) }} />
      <Row title={t('reminders.position.label')}>
        <IconButton label={t('reminders.moveUp.label', { name: item.name })} icon={<ArrowUp size={14} aria-hidden="true" />} disabled={index === 0} onClick={() => move(index - 1)} />
        <IconButton label={t('reminders.moveDown.label', { name: item.name })} icon={<ArrowDown size={14} aria-hidden="true" />} disabled={index === count - 1} onClick={() => move(index + 1)} />
      </Row>
    </RareRows>
    </div>
  </SlabPanel>
}
