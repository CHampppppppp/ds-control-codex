// ST-09 → UI-0.6.1: the next reminder due, on fixed clocks. The times themselves come from the App's scheduler (held to it
// in Swift by ReminderTimetableTests); here: what the page makes of them — ties in the App's play order, skipped and past
// times passed over, nothing guessed when no time is known, an edited reminder's old times never shown.
import { describe, expect, it } from 'vitest'
import { blankReminder, type ReminderEntry, type ReminderItem, type ReminderStatus } from '../contracts/reminders'
import { dayOffset, nextRing, scheduleKey } from './timetable'

const item = (id: string, more: Partial<ReminderItem> = {}): ReminderItem => ({ ...blankReminder([]), id, name: id, ...more })
const entry = (base: ReminderItem, upcoming: string[], more: Partial<ReminderEntry> = {}): ReminderEntry =>
  ({ ...base, label: base.name, next: upcoming[0] ?? null, upcoming: upcoming.map(at => ({ at, allowed: true })), ...more })
const status = (items: ReminderEntry[]): ReminderStatus => ({ workday: { start: 540, end: 1020 }, items, voice: 'missing', playing: null })
const now = Date.parse('2026-11-23T08:00:00Z'), nine = '2026-11-23T09:00:00Z', ten = '2026-11-23T10:00:00Z'
const ring = (items: ReminderItem[], entries: ReminderEntry[]) => {
  const next = nextRing(items, status(entries), now)
  return next && `${next.id}@${new Date(next.time).toISOString().slice(0, 16)}`
}

describe('the next reminder', () => {
  it('is the soonest one after now; a tie goes by priority, then the list', () => {
    const x = item('x'), y = item('y'), z = item('z', { priority: 5 })
    expect(ring([x, y], [entry(x, [ten]), entry(y, ['2026-11-23T07:59:00Z', nine])])).toBe('y@2026-11-23T09:00')
    expect(ring([x, y, z], [entry(x, [nine]), entry(y, [nine]), entry(z, [nine])])).toBe('z@2026-11-23T09:00')
    expect(ring([x, y], [entry(x, [nine]), entry(y, [nine])])).toBe('x@2026-11-23T09:00')
  })

  it('passes over a time the App will skip, also when it is the reported next one', () => {
    const focus = item('focus', { rule: { after: 50, repeat: true } })
    expect(ring([focus], [entry(focus, [], { next: nine, upcoming: [{ at: nine, allowed: false }, { at: ten, allowed: true }] })])).toBe('focus@2026-11-23T10:00')
    expect(ring([focus], [entry(focus, [], { next: nine, upcoming: [{ at: nine, allowed: false }] })])).toBeNull()
  })

  it('knows one beyond the 24 hours from its next time, and from an App that gives no list', () => {
    const weekly = item('weekly', { days: [6] }), { upcoming: _, ...old } = entry(weekly, [])
    expect(ring([weekly], [entry(weekly, [], { next: '2026-11-28T10:00:00Z' })])).toBe('weekly@2026-11-28T10:00')
    expect(ring([weekly], [{ ...old, next: nine }])).toBe('weekly@2026-11-23T09:00')
  })

  it('is none for battery, a timer not running and a reminder switched off', () => {
    const juice = item('juice', { rule: { battery: 20 } }), tea = item('tea', { rule: { after: 5 } }), off = item('off', { enabled: false })
    expect(ring([juice, tea, off], [entry(juice, []), entry(tea, []), entry(off, [nine])])).toBeNull()
  })

  it('never shows the old time of a reminder edited on the page', () => {
    const ran = item('a', { rule: { at: ['09:00'] } })
    expect(ring([{ ...ran, rule: { at: ['10:00'] } }], [entry(ran, [nine])])).toBeNull()
    // What the App writes back for the same rule: times sorted, windows as HH:MM; a name or a voice is not a new schedule.
    expect(scheduleKey({ ...ran, rule: { at: ['13:00', '9:00'] }, window: { start: '9:00', end: '18:00' } }))
      .toBe(scheduleKey({ ...ran, rule: { at: ['09:00', '13:00'] }, window: { start: '09:00', end: '18:00' }, name: '改名' }))
  })

  it('counts days by the wall clock on the days the clocks change (New York)', () => {
    const z = 'America/New_York'
    // 2026-11-01 01:30 EDT, before the hour repeats; the day is 25 hours long.
    const now = Date.parse('2026-11-01T05:30:00Z')
    expect(dayOffset(Date.parse('2026-11-02T04:59:00Z'), now, z)).toBe(0)    // 23:59 EST, same day
    expect(dayOffset(Date.parse('2026-11-02T05:00:00Z'), now, z)).toBe(1)    // 00:00 the next day
    // 2026-03-08: 23 hours long.
    const spring = Date.parse('2026-03-08T06:00:00Z')                       // 01:00 EST
    expect(dayOffset(Date.parse('2026-03-09T03:59:00Z'), spring, z)).toBe(0)  // 23:59 EDT
    expect(dayOffset(Date.parse('2026-03-09T04:00:00Z'), spring, z)).toBe(1)
  })
})
