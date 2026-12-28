// SETTINGS-REACH: everything `dsctl` and the configuration file can set has a row in the App, because not everybody has an
// Agent to ask. The list is the validator's own (docs/config-reference.md, which the Swift tests keep true), so a setting added
// there fails here until a page has it, or until `elsewhere` says which editor has it.
import { readFileSync } from 'node:fs'
import { act, render } from '@testing-library/react'
import { expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { forgetSections } from '../blocks'
import { previewDefaults, previewSnapshot } from '../preview/data'
import { settingsSections, settingsTabs } from './registry'

type Entry = { path: string; label: string; kind: string; min: number | null; max: number | null; options?: unknown[] }

/** Not a row of 设置 or 提醒 › 通用: where the App has it instead. */
const elsewhere: Record<string, string> = {
  'dictation.memoFeedback': '随手记 › 设置',
  'dictation.micLock': '设置 › 通用 › 麦克风 (`microphone.lock`)',
  'light.priority': '设置 › 手柄 › 各状态的灯光: the order of its list',
  'haptics.cues': '工坊 › 音圈',
  'haptics.bindings': '键位: the cue of each action',
  'haptics.appBindings': '键位: the cue of each action, in an App’s profile',
  'reminders.items': '提醒: the list itself',
  'triggerEffects.library': '工坊 › 扳机',
  'triggerEffects.apps': '键位: an App’s resting effect',
  'triggerUses.safety-wall': 'the old form of the two safety walls; read, never written',
  'parameters.standReminderMinutes': 'the old form of a reminder; `reminders.items` took over',
  'parameters.waterReminderMinutes': 'the old form of a reminder; `reminders.items` took over',
  'parameters.workdayStart': 'the old form of a reminder’s hours; `reminders.items` took over',
  'parameters.workdayEnd': 'the old form of a reminder’s hours; `reminders.items` took over',
}

const entries: Entry[] = readFileSync('../docs/config-reference.md', 'utf8').split('\n').flatMap(line => {
  const found = /^\| `([a-zA-Z]+\.[\w.-]+)` \| (.*?) \| (\w+) \| (\S*) ?\| (\S*) ?\| (.*?) ?\|$/.exec(line)
  if (!found) return []
  const [, path, label, kind, min, max, options] = found
  return [{ path, label, kind, min: min ? Number(min) : null, max: max ? Number(max) : null, ...(options ? { options: JSON.parse(`[${options}]`) as unknown[] } : {}) }]
})
const texts: Entry[] = ['slashText', 'atText'].map(path => ({ path, label: path, kind: 'text', min: null, max: null }))

it('has a row for every setting the command line and the file have', async () => {
  const parameters = entries.filter(entry => entry.path.startsWith('parameters.')).map(entry => ({ ...entry, path: entry.path.slice('parameters.'.length) }))
  const settings = [...entries.filter(entry => !entry.path.startsWith('parameters.')), ...texts]
  expect(parameters.length).toBeGreaterThan(40); expect(settings.length).toBeGreaterThan(50)
  const places = new Map<string, string[]>()
  const collect = (root: HTMLElement, place: string) => root.querySelectorAll<HTMLElement>('[data-setting]').forEach(row => {
    const path = row.dataset.setting!
    places.set(path, [...new Set([...places.get(path) ?? [], place])])
  })
  for (const tab of settingsTabs) {
    forgetSections()
    const f = fixture()
    Object.assign(f.envelope.catalog, { parameters, settings })
    Object.assign(f.envelope.config.parameters, previewDefaults.parameters)
    const { haptics, handoff, microphone } = previewSnapshot
    Object.assign(f.snapshot, { haptics, handoff, microphone })
    function Page() { const model = useDSControl(f.client, async () => true); return <>{settingsSections.filter(section => section.tab === tab).map(section => <div key={section.id}>{section.render(model)}</div>)}</> }
    const view = render(<PadProvider client={f.client}><Page /></PadProvider>)
    await act(async () => f.initial())
    collect(view.container, tab)
    // One layer in: 「更多」, the stick trial, the light's and the voice coil's own pages.
    // (`LayerRow` keeps a hidden mark after its row.) The list of backups has no settings, and asks the native side for itself.
    const doors = () => [...view.container.querySelectorAll<HTMLElement>('.b-layer-page [data-setting]')].filter(row => row.nextElementSibling?.matches('span[hidden]'))
    for (const path of doors().map(row => row.dataset.setting!).filter(path => path !== 'setup.backups')) {
      const door = doors().find(row => row.dataset.setting === path)!
      await act(async () => { (door.querySelector<HTMLElement>('button') ?? door).click() })
      collect(view.container, tab)
      await act(async () => { view.container.querySelector<HTMLElement>('.b-layer-back')!.click() })
    }
    view.unmount(); f.client.dispose()
  }
  const missing = [...parameters.map(entry => `parameters.${entry.path}`), ...settings.map(entry => entry.path)]
    .filter(path => !places.has(path) && !elsewhere[path])
  expect(missing).toEqual([])
  expect(Object.keys(elsewhere).filter(path => places.has(path)), 'now has a row: take it off the list').toEqual([])
  expect(places.get('parameters.agentStepDelay'), 'one place').toEqual(['agent'])
  expect(places.get('parameters.idleSleepMinutes')).toEqual(['controller'])
})
