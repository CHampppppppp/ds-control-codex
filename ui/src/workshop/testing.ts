// Native I/O boundary for component tests; the real bridge, model, navigation and editor run unchanged.
import { BridgeClient } from '../bridge'
import type { Config } from '../contracts'
import { blankReminder, stored, type ReminderItem } from '../contracts/reminders'
import type { Segment, Source, VoiceEntry } from '../contracts/workshop'
import { fixture } from '../test/setup'
import { settingValue } from '../settings/SettingRows'

export const source = (id = 'sample', seconds = 40): Source => ({ id, name: id, seconds,
  peak: Array.from({ length: seconds * 100 }, (_, i) => i % 100 < 70 ? 70 : 0),
  rms: Array.from({ length: seconds * 100 }, (_, i) => i % 100 < 70 ? -100 : -1000) })

export function workshopFixture() {
  const original = fixture(); original.client.dispose()
  const { envelope, snapshot } = original
  // ST-10: recording needs the microphone; a test of the refused case sets it back to 'denied'.
  snapshot.permissions = { ...snapshot.permissions, microphone: 'authorized' }
  const items = ['喝水', '起身'].map((name, i) => ({ ...blankReminder([]), id: i ? 'stand' : 'water', name, label: name, next: null }))
  snapshot.reminders = { workday: { start: 540, end: 1020 }, voice: 'placeholder', playing: null, items, cues: ['reminder-custom', 'reminder-water'], builtinVoices: ['water'] }
  envelope.catalog.parameters.push(...['reminderVolume', 'standReminderMinutes', 'waterReminderMinutes', 'workdayStart', 'workdayEnd'].map(path => ({ path, label: path === 'reminderVolume' ? '提醒音量' : path, kind: 'number' as const, min: 0, max: 1440 })))
  Object.assign(envelope.config.parameters, { reminderVolume: 100, standReminderMinutes: 30, waterReminderMinutes: 60, workdayStart: 540, workdayEnd: 1020 })
  envelope.catalog.settings = [
    { path: 'reminders.gapSeconds', label: '两条提醒间隔（秒）', kind: 'number', min: 0, max: 60 },
    { path: 'reminders.leadSeconds', label: '提示后多久说话（秒）', kind: 'number', min: 0, max: 5 },
  ]
  Object.assign(envelope.defaults, { reminders: { gapSeconds: 3, leadSeconds: 0.15 } })
  const messages: Array<{ id: string; type: string; payload: Record<string, unknown> }> = []
  const failures = new Set<string>(), held = new Set<string>()
  const voices: VoiceEntry[] = []
  const state = { outputs: [{ id: 'spk', name: 'Speakers (Realtek)' }, { id: 'hp', name: 'Headphones' }], imported: [source()], opened: { name: 'sample', sources: [source('saved', 3)], segments: [{ source: 'saved', start: 0, end: 3 }] }, recorded: source('recorded', 2),
    /** REC-LEVEL: what `level` answers while recording (set `stopped` to end it on its own). */
    level: { peaks: [64, 127] as number[], seconds: 0.5, stopped: undefined as string | undefined } }
  const reply = (message: typeof messages[number], result: unknown) => client.receive({ version: 1, id: message.id, ok: true, result })
  const currentItems = () => (settingValue(envelope.config, 'reminders.items') as ReminderItem[] | undefined) ?? items
  const client = new BridgeClient(raw => {
    const message = raw as typeof messages[number]; messages.push(message)
    queueMicrotask(() => {
      if (held.has(message.type)) return
      if (failures.has(message.type)) { client.receive({ version: 1, id: message.id, ok: false, error: { code: 'IO_ERROR', message: '操作失败', fields: [] } }); return }
      let result: unknown = {}
      switch (message.type) {
        case 'getConfig': result = structuredClone(envelope); break
        case 'getSnapshot': result = structuredClone(snapshot); break
        case 'validateConfig': result = { valid: true, fields: [] }; break
        case 'applyConfig':
          envelope.config = structuredClone(message.payload.config as Config)
          envelope.revision = { ...envelope.revision, counter: envelope.revision.counter + 1 }
          snapshot.reminders!.items = currentItems().map(item => ({ ...stored(item), label: item.name, next: null }))
          result = structuredClone(envelope); break
        case 'workshopList': result = { voices: [...voices], limit: 20 }; break
        case 'workshopOutputs': result = { outputs: [...state.outputs] }; break
        case 'workshopImport': result = { sources: state.imported }; break
        case 'workshopRecord': result = message.payload.action === 'start' ? { recording: true } : message.payload.action === 'level' ? { ...state.level } : { source: state.recorded }; break
        case 'workshopOpen': result = message.payload.path ? state.opened : { name: '', sources: [], segments: [] }; break
        case 'workshopPlay': result = { seconds: Number(message.payload.to ?? (message.payload.segments as Segment[]).reduce((sum, piece) => sum + piece.end - piece.start, 0)) - Number(message.payload.from ?? 0), output: message.payload.output ?? 'controller' }; break
        case 'workshopSave': {
          const seconds = (message.payload.segments as Segment[]).reduce((sum, piece) => sum + piece.end - piece.start, 0)
          result = { path: `assets/voice/${message.payload.name}.wav`, seconds }
          voices.push({ ...(result as { path: string; seconds: number }), name: String(message.payload.name), project: true }); break
        }
        case 'testReminder': case 'reminderTimer': result = structuredClone(snapshot.reminders); break
      }
      reply(message, result)
    })
  })
  return { client, messages, failures, held, reply, envelope, snapshot, state, voices, currentItems }
}
