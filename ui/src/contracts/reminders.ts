import { t } from '../i18n'
// CFG-REMIND: the reminder list as the configuration holds it (`reminders.items`) and as the snapshot reports it.
// The native side checks every field (Configuration+Reminders.swift); the page only builds the list and writes it
// whole with `applyParameter('reminders.items', list)`.

/** One of four rules. `at` is "HH:MM" times; `after` is a timer started from the page (or repeated). */
export type ReminderRule =
  | { every: number }
  | { at: string[] }
  | { after: number; repeat?: boolean }
  | { battery: number; rearm?: number }
export type ReminderRuleKind = 'every' | 'at' | 'after' | 'battery'
export const ruleKind = (rule: ReminderRule): ReminderRuleKind => Object.keys(rule).find(key => key !== 'repeat' && key !== 'rearm') as ReminderRuleKind

/** One of an alarm's voices: `builtin:<name>` or `assets/voice/….wav`; off keeps it without playing it. */
export interface AlarmVoice { path: string; enabled: boolean }
/** shuffle: each voice once per round in a random order; rotate: in list order (maintainer 2026-11-24: 乱序 / 轮播). */
export type VoiceOrder = 'shuffle' | 'rotate'
export const maxVoices = 16
/** A name's longest, in characters (Configuration+Reminders.swift). */
export const nameLength = 40

export interface ReminderItem {
  id: string; name: string; enabled: boolean; rule: ReminderRule
  /** ISO weekdays, 1 = Monday. */
  days: number[]
  window: { start: string; end: string }
  /** 0: never asks whether someone is there. */
  presenceMinutes: number
  cue: string
  /** Played one at a time in `order`; none switched on: the cue only. */
  voices: AlarmVoice[]
  order: VoiceOrder
  volume: number; priority: number
  /** The light state the bar shows while it rings; none: the bar stays as it is. */
  light?: string | null
}

/** ST-09: one slot the scheduler will meet (`ReminderPlan.upcoming`). `allowed` false: it comes outside the item's days
 *  or window and is skipped (a timer can). Whether someone is there is not known in advance. */
export interface ReminderSlot { at: string; allowed: boolean }

/** One item in the snapshot: the item plus what the schedule knows about it. */
export interface ReminderEntry extends ReminderItem {
  label: string
  next: string | null
  /** ST-09: every slot from the snapshot's `horizon.from` through `horizon.to`; absent from an App before ST-09. */
  upcoming?: ReminderSlot[]
  lastSlot?: { at: string; skipped: string | null }
  timer?: { running: boolean; remaining: number }
}
export interface ReminderStatus {
  workday: { start: number; end: number }
  items: ReminderEntry[]
  /** ST-09: what each item's `upcoming` covers: the scheduler's now and 24 hours on. */
  horizon?: { from: string; to: string }
  /** false: the file has no list yet; these are the four built from the old settings. */
  edited?: boolean
  voice: string; playing: string | null
  /** The voice playing now (with `playing`). */
  playingVoice?: string | null
  last?: { kind: string; at: string }
  builtinVoices?: string[]; cues?: string[]
  gapSeconds?: number; leadSeconds?: number
}

export const maxReminders = 32
export const weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'].map(day => t.of('weekday', `${day}.name`))

/** The item as written to the file: without what only the snapshot reports. */
export function stored(entry: ReminderEntry | ReminderItem): ReminderItem {
  const { id, name, enabled, rule, days, window, presenceMinutes, cue, volume, priority } = entry
  const item: ReminderItem = { id, name, enabled, rule, days: [...days], window: { ...window }, presenceMinutes, cue,
    voices: (entry.voices ?? []).map(voice => ({ ...voice })), order: entry.order ?? 'shuffle', volume, priority }
  if (entry.light) item.light = entry.light
  return item
}

/** An alarm with this voice added (switched on), or as it was when it already has it. */
export function withVoice(item: ReminderItem, path: string): ReminderItem {
  if (item.voices.some(voice => voice.path === path) || item.voices.length >= maxVoices) return item
  return { ...item, voices: [...item.voices, { path, enabled: true }] }
}

/** A new item: every hour on weekdays, through the day, the default cue and no voice yet. */
export function blankReminder(taken: string[]): ReminderItem {
  let n = 1
  while (taken.includes(`r${n}`)) n++
  return { id: `r${n}`, name: t('reminders.new.name'), enabled: true, rule: { every: 60 }, days: [1, 2, 3, 4, 5], window: { start: '09:00', end: '18:00' },
    presenceMinutes: 15, cue: 'reminder-custom', voices: [], order: 'shuffle', volume: 100, priority: 0 }
}
