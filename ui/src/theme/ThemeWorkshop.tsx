// R3-08 · 工坊 › 主题 (design.md §3.13 D, revised by §3.14; mock-theme-2.html). The workshop's bench like every tool: the
// sample (R3-07, TB-02) wearing the theme being looked at, a bar of real actions above it, the rack on the right.
//
// - 看和穿分开: the focus on the rack changes what the sample (and, while this page is open, the window) wears, not the
//   theme worn. 「用这套」 wears it.
// - TB-03 · 保存是真的 (§3.14.2): every own theme has what is stored (config.json) and what is in front of the eyes; when
//   they differ it is 「没保存」. Nothing is stored as it changes: 保存 (□, ⌘S) stores it, 「用这套」 stores it first. A change
//   to a preset makes an unsaved copy (「晴空 2」) and changes that; 新的一套, 复制一套, 随机 and a pasted theme are unsaved
//   too, and a second 随机 replaces the first while it is unsaved. Unsaved themes live on this page only: leaving
//   Workshop asks (`changed`, TB-01's question), and giving up drops them. The 32 own themes are counted on saving.
// - TB-03 · 撤销、重做 (§3.14.3): one history per theme — a colour, a lean (one drag or one held ← → is one step), a
//   texture, a name. Saving keeps the history; undoing back past it is 「没保存」 again. Two round buttons in the bar
//   (the controller walks to them), ⌘Z / ⇧⌘Z; no controller key of their own.
// - TB-03 · 黑条 (§3.14.1): name (renamed in place: Enter keeps, Esc gives up), pencil, undo, redo, save; the state tags;
//   用这套 · 复制一套 · 分享 · 删除. All round, never scrolled away.
// - TB-03 · 底栏 (§3.14.8): one true sentence — 「改了，还没保存」, 「在看 X，还没用上」 or 「正在用 X」, or what was just
//   done — and the page's keys □ 保存 · △ 用这套 beside ○.
// - ST-03 (STAGE design.md §3.2, approved-theme.png): the bar is on the paper above a framed sample of four scenes (样章 ·
//   键位 · 提醒 · 设置, one draft), the five colours, the lean and the texture in a column on the right, the rack under
//   both as one row of 微缩样章 in two groups (预设 · 自己的) with 「新的一套」 pinned at its end. 「随机一套」 is in the bar,
//   always there, and is the same `roll()` as before (rollTheme(), the unsaved roll replaced, theme-roll).
// Replaces 设置 › 通用's theme list and the 自己的主题 drawer (TASTE-601/602); 设置 keeps one row that comes here.
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Check, Dices, Redo2, Save, Share2, Undo2 } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { WorkshopEvent } from '../contracts/workshop'
import { Button, CopyButton, DeleteButton, Drawer, FieldError, IconButton, RenameButton, Row, Rows, TextField, useSectionShown } from '../blocks'
import { Tag } from '../blocks/tag'
import { ThemeRack } from '../blocks/themeRack'
import { CompareButton, ThemeCanvas } from '../blocks/themeCanvas'
import { palette, type Swatch } from '../blocks/fields'
import { useFooterDraft, usePadButton, usePadCue } from '../pad/PadLayer'
import { t, type TextKey } from '../i18n'
import { ALERT_FLOOR, ANGLE_MAX, ANGLE_MIN, derive, guardReadings, guardTheme, holdAlert, inkOn, roles, textures, type GuardId, type Palette, type Texture, type Theme } from './model'
import { hostChord, primaryHeld } from '../core/hostKeys'
import { rollTheme } from './roll'
import { tryTheme } from './current'
import { presets } from './presets'
import { ownThemes, storedTheme, type OwnTheme } from './stored'
import { lookOf, themeEntries, type ThemeEntry } from './entries'
import { decodeTheme, encodeTheme } from './share'

/** How many own themes there can be, and how long a name (Configuration.Theme.maxMine, ThemeLook.nameLength). */
export const MAX_MINE = 32
export const NAME_LENGTH = 24
/** Steps of one kind closer than this are one step of the history (a drag or a held ← → on the lean). */
export const STEP_GAP = 700

/** A free id for a new own theme: `mine-1`, `mine-2` … */
export function freeId(taken: Iterable<string>): string {
  const ids = new Set(taken)
  for (let n = 1; ; n++) if (!ids.has(`mine-${n}`)) return `mine-${n}`
}
/** 「晴空 2」, 「晴空 3」 …: the first such name no theme has. */
export function copyName(name: string, taken: readonly string[]): string {
  // ST-05: the name gives way, never the number (a name of 24 cut after the number was the same name for ever).
  for (let n = 2; ; n++) { const tail = ` ${n}`, next = [...name].slice(0, NAME_LENGTH - tail.length).join('').trimEnd() + tail; if (!taken.includes(next)) return next }
}
/** The same theme, as far as storing it goes (the name, the shape and the seven values). */
export function sameTheme(a: OwnTheme | null | undefined, b: OwnTheme | null | undefined): boolean {
  if (!a || !b) return a === b
  return a.name === b.name && a.shape === b.shape && a.angle === b.angle && a.tex === b.tex && roles.every(role => a.colors[role].toLowerCase() === b.colors[role].toLowerCase())
}

const roleKeys: Record<keyof Palette, TextKey> = { paper: 'theme.role.paper.label', ink: 'theme.role.ink.label', slab: 'theme.role.slab.label', acid: 'theme.role.acid.label', alert: 'theme.role.alert.label' }
const texKeys: Record<Texture, TextKey> = { flat: 'theme.tex.flat.label', holo: 'theme.tex.holo.label', glow: 'theme.tex.glow.label' }
const guardKeys: Record<GuardId, TextKey> = { inkPaper: 'theme.guard.inkPaper.label', inkSlab: 'theme.guard.inkSlab.label', inkAcid: 'theme.guard.inkAcid.label',
  inkAlert: 'theme.guard.inkAlert.label', acidFound: 'theme.guard.acidFound.label', alertLoud: 'theme.guard.alertLoud.label' }
/** Which place a guard reading is about (its mark stands there). */
const guardPlace: Record<GuardId, keyof Palette> = { inkPaper: 'ink', inkSlab: 'slab', inkAcid: 'acid', inkAlert: 'alert', acidFound: 'acid', alertLoud: 'alert' }
/** FIX-1207 · 9: the swatches a colour's strip offers — that colour in each preset (named by the preset), then the app's palette. */
const swatchesFor = (role: keyof Palette): Swatch[] => {
  const seen = new Set<string>(), list: Swatch[] = []
  const add = (swatch: Swatch) => { const value = swatch.value.toLowerCase(); if (!seen.has(value)) { seen.add(value); list.push({ ...swatch, value }) } }
  for (const preset of presets) add({ id: `${role}-${preset.id}`, value: preset.theme.colors[role], name: t(preset.name as TextKey) })
  for (const color of palette) add({ id: color.id, value: color.value, name: t.of('color', `${color.id}.name`) })
  return list
}

/**
 * ST-04 · 对比度保护 (STAGE design.md §3.1): what the guards will do to `value` tried as `role` on `theme`, said with the
 * reason and the result — 警示 is stored held at its floor against 底色 (guard 3), 字色 too faint on 底色 is painted black
 * or white (guard 1), 高光 too near 底色 or 面板 gets an outline round the focus (guard 2). Null when it shows as picked.
 */
export function guardNote(theme: Theme, role: keyof Palette, value: string): string | null {
  const colors = { ...theme.colors, [role]: value.toLowerCase() }
  const notes: string[] = []
  if (role === 'alert' || role === 'paper') {
    const held = holdAlert(colors.paper, colors.alert)
    if (held !== colors.alert) notes.push(t('theme.guard.alert.status', { floor: ALERT_FLOOR, hex: held.toUpperCase() }))
  }
  if (role === 'ink' || role === 'paper') {
    const painted = inkOn(colors.paper, colors.ink)
    if (painted !== colors.ink) notes.push(t('theme.guard.ink.status', { hex: painted.toUpperCase() }))
  }
  if ((role === 'acid' || role === 'paper' || role === 'slab') && derive({ ...theme, colors }).focusLine !== 'transparent') notes.push(t('theme.guard.focus.status'))
  return notes.length ? notes.join(' · ') : null
}

const angleText = (angle: number) => angle === 0 ? t('theme.angle.upright.label') : t(angle > 0 ? 'theme.angle.right.label' : 'theme.angle.left.label', { degrees: Math.abs(angle) })
const ownOf = (entry: ThemeEntry): OwnTheme => ({ name: entry.name, ...entry.theme, colors: { ...entry.theme.colors } })

interface History { undo: OwnTheme[]; redo: OwnTheme[] }

export function ThemeWorkshop({ model, emit, fresh, changed }: { model: DSControlModel; emit: (event: WorkshopEvent) => void
  /** FIX-1208 · 2: opened for 「新的一套」 from 设置 › 通用: start on a copy of the worn theme. */
  fresh?: boolean
  /** TB-03: whether a theme here is unsaved (Workshop asks before it is left; TB-01 words the question). */
  changed?: (dirty: boolean) => void }) {
  const cue = usePadCue()
  const block = model.envelope?.config.theme
  const worn = model.snapshot?.theme ?? storedTheme(block)
  // What is stored: config.json's own themes, and those saved here whose new configuration has not come back yet.
  // `seen` is what the configuration held for that id when it was saved: once it holds something else, it is the truth again
  // (native's own correction, `dsctl theme set`, 撤销), so a theme changed elsewhere later shows here too (ST-05, T6).
  const [justSaved, setJustSaved] = useState<Record<string, { theme: OwnTheme | null; seen: string }>>({})
  const held = (id: string) => JSON.stringify(block?.mine?.[id] ?? null)
  const latestHeld = useRef(held); latestHeld.current = held
  const stored = useMemo(() => {
    const all = ownThemes(block)
    for (const [id, { theme, seen }] of Object.entries(justSaved)) if (held(id) === seen) { if (theme) all[id] = theme; else delete all[id] }
    return all
  }, [block, justSaved])   // eslint-disable-line react-hooks/exhaustive-deps -- `held` reads `block`
  useEffect(() => { setJustSaved(all => { const waiting = Object.entries(all).filter(([id, { seen }]) => held(id) === seen); return waiting.length === Object.keys(all).length ? all : Object.fromEntries(waiting) }) }, [block])   // eslint-disable-line react-hooks/exhaustive-deps
  // What is in front of the eyes, where it is not what is stored (an edit, or a theme never stored), in the order made.
  const [now, setNow] = useState<Record<string, OwnTheme>>({})
  const [history, setHistory] = useState<Record<string, History>>({})
  // The last roll while it is unsaved: the next roll replaces it.
  const [rolled, setRolled] = useState<string | null>(null)
  /** The ids sent to be stored from here: one that turns up in the configuration without having been is someone else's. */
  const sent = useRef(new Set<string>())
  const before = useRef(stored)
  // ST-05 (T4, T6): what is stored changed (saved here, or by `dsctl`, 撤销, an import). A theme that was not being edited
  // follows it; an edit stays an edit; an unsaved theme whose id was taken elsewhere meanwhile gets another id, so
  // saving it never writes over that one.
  useLayoutEffect(() => {
    const was = before.current
    before.current = stored
    if (was === stored) return
    const kept: Record<string, OwnTheme> = {}, renamed: Record<string, string> = {}
    for (const [id, theme] of Object.entries(now)) {
      if (id in stored && (sameTheme(theme, stored[id]) || sameTheme(theme, was[id]))) continue
      if (id in stored && !(id in was) && !sent.current.has(id)) { renamed[id] = freeId([...Object.keys(stored), ...Object.keys(now), ...Object.values(renamed)]); kept[renamed[id]] = theme } else kept[id] = theme
    }
    if (Object.keys(kept).length === Object.keys(now).length && !Object.keys(renamed).length) return
    setNow(kept)
    if (!Object.keys(renamed).length) return
    setHistory(all => Object.fromEntries(Object.entries(all).map(([id, steps]) => [renamed[id] ?? id, steps])))
    setRolled(id => id && (renamed[id] ?? id)); setLooking(id => id && (renamed[id] ?? id))
  }, [stored])   // eslint-disable-line react-hooks/exhaustive-deps -- only when what is stored changes
  const current = (id: string): OwnTheme | undefined => now[id] ?? stored[id]
  const dirtyOf = (id: string) => id in now && !sameTheme(now[id], stored[id])
  const unsavedIds = Object.keys(now).filter(dirtyOf)

  const presetEntries = themeEntries(undefined).filter(item => !item.own)
  const ownIds = [...Object.keys(stored).sort((a, b) => current(a)!.name.localeCompare(current(b)!.name)), ...Object.keys(now).filter(id => !(id in stored))]
  const entries: ThemeEntry[] = [...presetEntries, ...ownIds.map(id => ({ id, name: current(id)!.name, theme: lookOf(current(id)!), own: true }))]
  // Until a theme is looked at, the one worn (also when the configuration comes after the page).
  const [picked, setLooking] = useState<string | null>(null)
  const looking = picked ?? worn.id
  const entry: ThemeEntry = entries.find(item => item.id === looking) ?? entries[0]
  const own = entry.own ? current(entry.id)! : null
  const dirty = own !== null && dirtyOf(entry.id)
  const steps = history[entry.id] ?? { undo: [], redo: [] }
  const [said, setSaid] = useState<string | null>(null)
  const [naming, setNaming] = useState<string | null>(null)
  const [sharing, setSharing] = useState(false)
  /** ST-04 · 按住对照 is held (the theme before editing is shown). */
  const [comparing, setComparing] = useState(false)
  const names = entries.map(item => item.name)

  const open = useSectionShown()
  // ST-05 (T6): changed elsewhere while this page is open: read it again, so what is stored here is what is stored.
  useEffect(() => { if (open && model.stale) void model.resyncTheme() }, [open, model.stale])   // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { changed?.(unsavedIds.length > 0) }, [unsavedIds.length > 0])   // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => () => changed?.(false), [])   // eslint-disable-line react-hooks/exhaustive-deps

  const look = (id: string) => { if (id !== looking) { setLooking(id); setNaming(null); cue('detent') } }
  /** A new unsaved own theme with these values, looked at at once. */
  const make = (theme: OwnTheme, text: string): string => {
    const id = freeId([...Object.keys(stored), ...Object.keys(now)])
    setNow(all => ({ ...all, [id]: { ...theme, colors: { ...theme.colors } } }))
    setLooking(id); setNaming(null); setSaid(text)
    return id
  }
  const copy = (from: ThemeEntry, then?: (theme: OwnTheme) => OwnTheme, quiet = false) => {
    // Every step of the copy's history says where it came from, so one gone back to and saved still does.
    const origin = from.own ? current(from.id)?.from : from.id
    const name = copyName(from.name, names), base: OwnTheme = { ...ownOf(from), name, ...origin ? { from: origin } : {} }, made = then ? then(base) : base
    const id = make(made, then && !from.own ? t('theme.workshop.copied.status', { name }) : t('theme.workshop.made.status', { name }))
    if (!sameTheme(base, made)) setHistory(all => ({ ...all, [id]: { undo: [base], redo: [] } }))
    // Quiet: a box opening on the copy's name says `open` itself (重命名 on a preset; ST-15 R-03).
    if (!quiet) cue('open')
    return id
  }
  const started = useRef(false)
  useEffect(() => {
    if (!fresh || started.current) return
    started.current = true
    copy(entry)
  }, [fresh])   // eslint-disable-line react-hooks/exhaustive-deps

  // One step of the history: the theme as it was goes on the undo list (a run of the same kind of step is one step).
  const last = useRef<{ id: string; kind: string; at: number } | null>(null)
  /** 预设只读: a change to a preset goes to an unsaved copy of it, said on the footer. */
  const change = (patch: (theme: OwnTheme) => OwnTheme, kind: string) => {
    if (!own) { last.current = { id: copy(entry, patch), kind, at: Date.now() }; return }
    const id = entry.id, before = own, after = patch(before)
    if (sameTheme(before, after)) return
    const run = last.current?.id === id && last.current.kind === kind && Date.now() - last.current.at < STEP_GAP
    last.current = { id, kind, at: Date.now() }
    setNow(all => ({ ...all, [id]: after }))
    if (!run) setHistory(all => ({ ...all, [id]: { undo: [...all[id]?.undo ?? [], before], redo: [] } }))
    else setHistory(all => ({ ...all, [id]: { undo: all[id]?.undo ?? [before], redo: [] } }))
  }
  const color = (role: keyof Palette, value: string) => change(theme => {
    const wanted = { ...theme.colors, [role]: value.toLowerCase() }
    const held = guardTheme({ ...theme, colors: wanted }).colors
    // The guard stops 警示 at its floor against 底色: say why and what it was corrected to, with the cue of a refusal.
    if (held.alert !== wanted.alert) { cue('deny'); setSaid(t('theme.workshop.guard.status', { floor: ALERT_FLOOR, hex: held.alert.toUpperCase() })) }
    return { ...theme, colors: held }
  }, `color-${role}-${Date.now()}`)
  /** 撤销 / 重做: one step back or forth in this theme's history, with a detent. */
  const travel = (back: boolean) => {
    const list = back ? steps.undo : steps.redo
    if (!own || !list.length) { cue('deny'); return }
    const to = list.at(-1)!, id = entry.id
    setHistory(all => ({ ...all, [id]: back ? { undo: list.slice(0, -1), redo: [...steps.redo, own] } : { undo: [...steps.undo, own], redo: list.slice(0, -1) } }))
    setNow(all => ({ ...all, [id]: to }))
    last.current = null; setNaming(null); cue('detent')
  }
  /** 保存: what is in front of the eyes is stored. False when it could not be. The press's cue is played here, at the press
   *  (□ and ⌘S have no other), and the answer coming back only sounds when it is a refusal (ST-15 input-spec §4, R-02). */
  const saving = useRef(false)
  const save = async (): Promise<boolean> => {
    if (!own || !dirty) return true
    const id = entry.id, theme = own
    if (saving.current) { cue('deny'); return false }
    if (!(id in stored) && Object.keys(stored).length >= MAX_MINE) { cue('deny'); setSaid(t('theme.workshop.full.status', { max: MAX_MINE })); return false }
    cue('activate')
    const seen = held(id), known = sent.current.has(id)
    saving.current = true; sent.current.add(id)
    const ok = await model.saveTheme(id, theme, id === worn.id)
    saving.current = false
    if (!ok) { if (!known) sent.current.delete(id); emit('save-failed'); cue('deny'); return false }
    if (latestHeld.current(id) === seen) setJustSaved(all => ({ ...all, [id]: { theme, seen } }))
    setRolled(last => last === id ? null : last)
    emit('saved'); setSaid(t('theme.workshop.saved.status', { name: theme.name }))
    return true
  }
  /** TASTE-606 · 随机: a new unsaved theme rolled through the guards; while it is unsaved the next roll replaces it. */
  const roll = () => {
    const replaced = rolled !== null && !(rolled in stored) ? rolled : null
    if (replaced) { setNow(all => { const { [replaced]: _, ...rest } = all; return rest }); setHistory(all => { const { [replaced]: _, ...rest } = all; return rest }) }
    const base = t('theme.roll.name.label'), taken = names.filter((_, i) => entries[i].id !== replaced)
    const name = taken.includes(base) ? copyName(base, taken) : base
    const id = make({ name, ...rollTheme().theme }, t('theme.roll.made.status'))
    setRolled(id); cue('theme-roll')
  }
  const wear = async () => {
    if (entry.id === worn.id && !dirty) return
    if (dirty) { if (!await save()) return } else cue('activate')
    // What was saved stays saved when it cannot be worn.
    if (await model.wearTheme(entry.id, true)) { emit('saved'); setSaid(t('theme.workshop.wore.status', { name: entry.name })) } else { emit('save-failed'); cue('deny') }
  }
  const remove = async () => {
    if (!own || !await model.confirmDiscard(t('theme.mine.delete.question', { name: own.name }))) return
    const id = entry.id, seen = held(id)
    if (id in stored && !await model.saveTheme(id, null, id === worn.id)) { emit('save-failed'); cue('deny'); return }
    if (id in stored && latestHeld.current(id) === seen) setJustSaved(all => ({ ...all, [id]: { theme: null, seen } }))
    setNow(all => { const { [id]: _, ...rest } = all; return rest })
    setHistory(all => { const { [id]: _, ...rest } = all; return rest })
    cue('close'); setSaid(t('theme.workshop.deleted.status', { name: own.name }))
    setLooking(id === worn.id ? 'clearSky' : worn.id)
  }
  /** 重命名 in place: the name becomes a box (a preset's pencil first makes the unsaved copy). */
  const startNaming = () => {
    if (own) { setNaming(own.name); return }
    copy(entry, theme => theme, true)
    setNaming(copyName(entry.name, names))
  }
  const rename = (text: string) => {
    const name = text.trim()
    if (name && [...name].length <= NAME_LENGTH) change(theme => ({ ...theme, name }), `name-${Date.now()}`)
  }

  // □ saves (the controller's square, taken while this page is in front); ⌘S, ⌘Z and ⇧⌘Z on the keyboard.
  usePadButton('square', open ? () => { if (dirty) void save(); else cue('deny') } : null)
  const keys = useRef({ save, travel, dirty }); keys.current = { save, travel, dirty }
  useEffect(() => {
    if (!open) return
    const press = (event: KeyboardEvent) => {
      if (!primaryHeld(event) || event.altKey) return
      const key = event.key.toLowerCase()
      if (key === 's') { event.preventDefault(); if (keys.current.dirty) void keys.current.save(); else cue('deny'); return }
      // In a text box ⌘Z is the box's own.
      if (key !== 'z' || (event.target instanceof HTMLElement && event.target.closest('input, textarea, [contenteditable]'))) return
      event.preventDefault(); keys.current.travel(!event.shiftKey)
    }
    window.addEventListener('keydown', press)
    return () => window.removeEventListener('keydown', press)
  }, [open, cue])

  // The footer (§3.14.8): one true sentence, or what was just done. R3-18: only while this tool is the one open.
  const sentence = comparing ? t('theme.compare.status') : said ?? (dirty ? t('theme.workshop.unsaved.status', { name: entry.name })
    : entry.id !== worn.id ? t('theme.workshop.looking.status', { name: entry.name }) : t('theme.workshop.wearing.status', { name: entry.name }))
  useFooterDraft(open ? { count: 1, text: sentence, onApply: () => { if (dirty) void save(); else if (entry.id !== worn.id) void wear() } } : null)
  useEffect(() => { if (said) { const id = window.setTimeout(() => setSaid(null), 5000); return () => window.clearTimeout(id) } }, [said])

  // FIX-1207: the colour a place is being picked as, worn by the sample at once (配完即所得); kept when it is put down.
  const [drafting, setDrafting] = useState<{ role: keyof Palette; color: string } | null>(null)
  // ST-04 · 按住对照: while held, the theme as it was when editing it began (the first step of its history); nothing else
  // changes — the draft, the history and what is stored stay as they are. The window wears it too, so what reads the
  // window's theme rather than the sample's (the controller drawing in the 键位 scene) follows.
  const first = own ? steps.undo[0] : undefined
  const base = useMemo(() => first ? lookOf(first) : null, [first])
  // D-01: nothing to compare with any more (undone, saved): the button is let go too.
  useEffect(() => { if (!base) setComparing(false) }, [base])
  useEffect(() => { setComparing(false) }, [entry.id, open])
  const drafted = useMemo(() => drafting ? { ...entry.theme, colors: { ...entry.theme.colors, [drafting.role]: drafting.color } } : entry.theme, [drafting, entry.theme])
  const shown = comparing && base ? base : drafted
  // A guard reading under its floor: a quiet mark on the place it is about.
  const warnings: Record<keyof Palette, string[]> = { paper: [], ink: [], slab: [], acid: [], alert: [] }
  for (const reading of guardReadings(drafted)) if (!reading.ok) warnings[guardPlace[reading.id]].push(`${t(guardKeys[reading.id])} ${reading.value.toFixed(1)}`)
  const swatches = useMemo(() => Object.fromEntries(roles.map(role => [role, swatchesFor(role)])) as Record<keyof Palette, Swatch[]>, [])
  const spots = Object.fromEntries(roles.map(role => [role, { name: t(roleKeys[role]), value: entry.theme.colors[role], warnings: warnings[role],
    colors: swatches[role], onCommit: (value: string) => color(role, value), guard: (value: string) => guardNote(entry.theme, role, value) }])) as
    Record<keyof Palette, { name: string; value: string; warnings: string[]; colors: Swatch[]; onCommit: (value: string) => void; guard: (value: string) => string | null }>
  // FIX-1207: the whole window wears it while this page is open (the page is the sample); leaving puts the worn one back.
  useEffect(() => { tryTheme(open ? shown : null) }, [shown, open])
  useEffect(() => () => tryTheme(null), [])
  /** The lean set to a value (a held ← → or a drag on the slab's edge is one step of the history). */
  const setAngle = (value: number) => {
    const next = Math.max(ANGLE_MIN, Math.min(ANGLE_MAX, Math.round(value)))
    if (next === entry.theme.angle) return false
    change(theme => ({ ...theme, angle: next }), 'angle'); return true
  }
  const setTex = (value: string) => {
    const next = textures.find(tex => tex === value)
    if (next && next !== entry.theme.tex) { change(theme => ({ ...theme, tex: next }), `tex-${Date.now()}`); cue('select') }
  }
  const wearOff = entry.id === worn.id && !dirty
  const rack = entries.map(item => ({ ...item, group: t(item.own ? 'theme.workshop.own.status' : 'theme.workshop.preset.status'),
    note: item.own && dirtyOf(item.id) ? t('theme.rack.unsaved.label') : item.id === worn.id ? t('theme.rack.worn.label') : undefined }))
  return <>
    <ThemeCanvas theme={shown} label={t('theme.sample.label')} colors={spots} palette={t('theme.workshop.palette.label')}
      keys={`save:${t('theme.workshop.save.action')};primary:${t('theme.workshop.wear.action')}`}
      onScene={() => setComparing(false)}
      onDraft={(role, value) => setDrafting(value ? { role, color: value } : current => current?.role === role ? null : current)}
      angle={{ name: t('theme.angle.label'), value: entry.theme.angle, min: ANGLE_MIN, max: ANGLE_MAX, text: angleText, onSet: setAngle }}
      texture={{ name: t('theme.tex.label'), value: entry.theme.tex, options: textures.map(tex => ({ value: tex, label: t(texKeys[tex]) })), onSet: setTex }}
      bar={{
        label: t('theme.workshop.actions.label'),
        name: <>
          {naming !== null
            ? <TextField label={t('theme.mine.name.label')} value={naming} maxLength={NAME_LENGTH} openEditing onCommit={rename} onEnd={() => setNaming(null)} />
            : <h2>{entry.name}</h2>}
          <RenameButton round of={entry.name} onClick={startNaming} />
        </>,
        tags: <>
          {/* Most telling first: when the bar is narrow they give way (themeCanvas.css). */}
          {dirty && <Tag tone="alert">{t('theme.workshop.unsaved.label')}</Tag>}
          {entry.id === worn.id && <Tag tone="solid">{t('theme.worn.status')}</Tag>}
          <Tag tone="line">{t(own ? 'theme.workshop.own.status' : 'theme.workshop.preset.status')}</Tag>
        </>,
        actions: <>
          {/* ST-03: 「随机一套」 is always here (handoff §4.2), whatever theme is looked at. */}
          <Button kind="quiet" data-theme-action="roll" icon={<Dices size={16} aria-hidden="true" />} onClick={roll}>{t('theme.roll.action')}</Button>
          <IconButton round label={t('undo.action')} hint={hostChord('Z')} icon={<Undo2 size={17} aria-hidden="true" />} disabled={!steps.undo.length} onClick={() => travel(true)} />
          <IconButton round label={t('redo.action')} hint={hostChord('Z', true)} icon={<Redo2 size={17} aria-hidden="true" />} disabled={!steps.redo.length} onClick={() => travel(false)} />
          <CompareButton label={t('theme.compare.action')} release={t('theme.compare.release.action')} on={comparing && !!base} disabled={!base} onHold={setComparing} />
          <Button lit={dirty} disabled={!dirty || model.busy} icon={dirty ? <Save size={16} aria-hidden="true" /> : <Check size={16} aria-hidden="true" />}
            onClick={() => void save()}>{dirty ? t('theme.workshop.save.action') : t('theme.workshop.clean.status')}</Button>
          <Button kind="secondary" data-pad-primary="" disabled={wearOff || model.busy} onClick={() => void wear()}>{t('theme.workshop.wear.action')}</Button>
          <Button kind="quiet" onClick={() => copy(entry)}>{t('theme.mine.copy.action')}</Button>
          <IconButton round label={t('theme.workshop.share.action')} icon={<Share2 size={16} aria-hidden="true" />} onClick={() => setSharing(true)} />
          {own && <DeleteButton round of={own.name} onClick={() => void remove()} />}
        </>,
      }}
      rack={<ThemeRack label={t('theme.workshop.rack.label')} themes={rack} looking={entry.id} worn={worn.id} onLook={look} onPick={look} shelf
        end={{ label: t('theme.workshop.new.action'), onPress: () => copy(entry) }} />} />
    {sharing && <ShareDrawer entry={entry} onClose={() => setSharing(false)}
      onImport={(name, theme) => { make({ name, ...guardTheme(theme) }, t('theme.workshop.made.status', { name })); cue('open'); setSharing(false) }} />}
  </>
}

/** 分享 (TASTE-603, as before): the text of the theme being looked at, and a text pasted in as a new (unsaved) own theme. */
function ShareDrawer({ entry, onClose, onImport }: { entry: ThemeEntry; onClose: () => void
  onImport: (name: string, theme: ThemeEntry['theme']) => void }) {
  const [pasted, setPasted] = useState('')
  const [error, setError] = useState<string | null>(null)
  const take = () => {
    const decoded = decodeTheme(pasted)
    if (!decoded.ok) { setError(t(decoded.error, decoded.values)); return }
    onImport(decoded.name, decoded.theme)
  }
  const text = encodeTheme(entry.name, lookOf({ name: entry.name, ...entry.theme }))
  return <Drawer title={t('theme.workshop.share.action')} back={entry.name} onClose={onClose}>
    <Rows>
      <Row title={t('theme.share.export.label')}>
        <TextField label={t('theme.share.export.label')} value={text} readOnly />
        <CopyButton text={text} of={entry.name} />
      </Row>
      <Row title={t('theme.share.import.label')}>
        <TextField label={t('theme.share.import.label')} value={pasted} live onCommit={text => { setPasted(text); setError(null) }} onEnter={take} />
        <Button disabled={!pasted.trim()} onClick={take}>{t('theme.share.import.action')}</Button>
      </Row>
    </Rows>
    <FieldError>{error}</FieldError>
  </Drawer>
}
