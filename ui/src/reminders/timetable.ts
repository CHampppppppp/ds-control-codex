// ST-09 → UI-0.6.1 · 下一个响的提醒。The times come from the App's own scheduler (`ReminderPlan.upcoming`, held to
// `ReminderPlan.check` by ReminderTimetableTests); the page never works a rule out itself. A reminder just edited on the
// page and not yet run by the App has no next time until the App has it (never the old rule's time under the new one).
import type { ReminderItem, ReminderStatus } from '../contracts/reminders'

const hhmmOf = (text: string) => { const [h, m] = text.split(':').map(Number); return `${String(h || 0).padStart(2, '0')}:${String(m || 0).padStart(2, '0')}` }
/** What decides when a rule rings, as the App writes it back (times sorted, windows as HH:MM): equal means the App's
 *  times are this rule's times. A battery rule has no times, so its level does not count. */
export function scheduleKey(item: ReminderItem): string {
  const rule = item.rule
  const when = 'every' in rule ? { every: rule.every } : 'at' in rule ? { at: rule.at.map(hhmmOf).sort() }
    : 'after' in rule ? { after: rule.after, repeat: !!rule.repeat } : { battery: true }
  return JSON.stringify({ on: item.enabled, when, days: [...item.days].sort(), window: [hhmmOf(item.window.start), hhmmOf(item.window.end)] })
}

/** The calendar day of `ms` on the wall clock of `zone` (default: the Mac's own), as a day number. */
function dayNumber(ms: number, zone?: string): number {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-US', { timeZone: zone, year: 'numeric', month: 'numeric', day: 'numeric' })
    .formatToParts(ms).map(part => [part.type, part.value]))
  return Date.UTC(Number(parts.year), Number(parts.month) - 1, Number(parts.day)) / 86_400_000
}
/** Calendar days from `now`'s day to `time`'s (0 today, 1 tomorrow) on the wall clock, across a change of the clocks too. */
export const dayOffset = (time: number, now: number, zone?: string): number => dayNumber(time, zone) - dayNumber(now, zone)

/**
 * The reminder that rings next after `now`, and when; null when none is known. `items` are the page's (just written),
 * `status` the App's. A time outside a reminder's days or hours is skipped there, so it does not count. A tie goes to the
 * one the App plays first: higher priority, then the list's order.
 */
export function nextRing(items: ReminderItem[], status: ReminderStatus, now: number): { id: string; time: number } | null {
  const runtime = new Map(status.items.map(entry => [entry.id, entry]))
  let first: { id: string; time: number; priority: number } | null = null
  for (const item of items) {
    const known = runtime.get(item.id)
    if (!item.enabled || !known || scheduleKey(known) !== scheduleKey(item)) continue
    const slots = [...known.upcoming ?? []]
    // Past the 24 hours `upcoming` covers (or from an App without it): the one next time the App reports.
    if (known.next && !slots.some(slot => slot.at === known.next)) slots.push({ at: known.next, allowed: true })
    const time = Math.min(...slots.filter(slot => slot.allowed).map(slot => Date.parse(slot.at)).filter(at => at > now))
    if (!Number.isFinite(time)) continue
    if (!first || time < first.time || (time === first.time && item.priority > first.priority)) first = { id: item.id, time, priority: item.priority }
  }
  return first && { id: first.id, time: first.time }
}
