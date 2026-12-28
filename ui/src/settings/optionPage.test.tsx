// UI-0.6.1: the rarely changed rows come last on every 设置 page, and shares are read and set in percent.
import { act, render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { settingItem } from './context'
import { amountProps, shownNumber } from './SettingRows'
import { settingsSections, type SettingsTab } from './registry'

async function open(tab: SettingsTab) {
  const f = fixture()
  function Harness() { return <>{settingsSections.filter(section => section.tab === tab).map(section => <div key={section.id}>{section.render(useDSControl(f.client, async () => true))}</div>)}</> }
  const view = render(<PadProvider client={f.client}><Harness /></PadProvider>)
  await act(async () => f.initial())
  return { f, view }
}

describe('「不常用」排在每页最后', () => {
  it.each(['controller', 'input', 'agent', 'general'] as const)('%s', async tab => {
    const { f, view } = await open(tab)
    const groups = [...view.container.querySelectorAll('.b-layer-page > .b-opt-group')].map(group => group.getAttribute('aria-label'))
    const rare = groups.filter(name => name === t('settings.rare.title'))
    expect(groups.length).toBeGreaterThan(0)
    expect(rare.length).toBeLessThanOrEqual(1)
    if (rare.length) expect(groups.at(-1)).toBe(t('settings.rare.title'))
    if (tab === 'general') expect(rare).toHaveLength(1)
    f.client.dispose()
  })
})

describe('比例按百分比读写', () => {
  it('shows percent and stores the fraction', () => {
    const stored: (number | undefined)[] = []
    const row = amountProps({ value: 0.29, min: 0.05, max: 0.98, step: 0.01 }, 100, next => stored.push(next))
    expect([row.value, row.min, row.max, row.step]).toEqual([29, 5, 98, 1])
    row.onCommit(57); row.onCommit(undefined)
    expect(stored).toEqual([0.57, undefined])
    // A hand-written 0.925 is not shown as 93%.
    expect(amountProps({ value: 0.925, min: 0, max: 1 }, 100, () => {}).decimals).toBe(1)
    expect(shownNumber('safeThreshold', '保险扳机阈值', 0.92)).toBe('92%')
    expect(shownNumber('repeatDelay', '重复等待（秒）', 0.4)).toBeUndefined()
  })
  it('the context panel reads the default and the range the same way', () => {
    const model = { envelope: { catalog: { parameters: [{ path: 'safeThreshold', label: '保险扳机阈值', kind: 'number', min: 0.7, max: 0.98 }] }, defaults: { parameters: { safeThreshold: 0.92 } } } }
    const item = settingItem(model as never, 'parameters.safeThreshold')
    expect([item.default, item.range]).toEqual(['92%', '70–98%'])
  })
})
