import type { DSControlModel } from '../hooks/useDSControl'
import { maxVoices, stored, withVoice, type ReminderItem, type ReminderStatus } from '../contracts/reminders'
import { settingValue } from '../settings/SettingRows'
import { t } from '../i18n'

/** Bind against the effective configuration, preserving other reminders and unapplied mapping drafts. */
export function reminderItems(model: DSControlModel): ReminderItem[] {
  return (settingValue(model.envelope?.config, 'reminders.items') as ReminderItem[] | undefined)
    ?? (model.snapshot?.reminders as ReminderStatus | undefined)?.items ?? []
}

/** Adds a voice saved in Workshop to the alarm (one it already has stays as it is). */
export async function bindVoice(model: DSControlModel, id: string, path: string): Promise<void> {
  const items = reminderItems(model)
  const target = items.find(item => item.id === id)
  if (!target) throw new Error(t('reminders.voice.deleted.error'))
  // ST-11: a full list says so; `withVoice` alone would leave the rule as it was and the voice would seem added.
  if (target.voices.length >= maxVoices && !target.voices.some(voice => voice.path === path)) throw new Error(t('reminders.voice.full.error', { max: maxVoices }))
  if (!await model.applyParameter('reminders.items', items.map(item => item.id === id ? withVoice(stored(item), path) : stored(item)))) {
    throw new Error(t('reminders.voice.bind.error'))
  }
}

/** ST-11: the request's reminder is gone (deleted elsewhere while the voice was being made). */
export const reminderGone = (model: DSControlModel, id: string | undefined): boolean => !!id && !reminderItems(model).some(item => item.id === id)

/** What macOS sees as the same file name. */
export const sameVoice = (a: string, b: string): boolean => a.normalize('NFC').toLowerCase() === b.normalize('NFC').toLowerCase()

/** ST-11: a name for a new voice of this reminder that no voice has yet (「喝水」, then 「喝水 2」…): saving under a taken
 *  name replaces that file, and with it a voice this reminder or another one plays. */
export function freeVoiceName(name: string, taken: readonly string[]): string {
  const clean = [...name.replace(/[/\\:~*?"<>|]/g, ' ').replace(/^[.\s]+/, '').trim()].slice(0, 36).join('').trim()
  if (!clean) return ''
  const has = (candidate: string) => taken.some(path => sameVoice(path, `assets/voice/${candidate}.wav`))
  if (!has(clean)) return clean
  let n = 2
  while (has(`${clean} ${n}`)) n++
  return `${clean} ${n}`
}
