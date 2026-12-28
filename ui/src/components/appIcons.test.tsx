// ONE-DEV: the 方案 list shows each App's own icon; the letter stands until it comes, and stays for an App without one.
import { act, render } from '@testing-library/react'
import { expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { ProfilePanel } from './ProfileBar'

it('asks for one icon after another, once, and keeps the letter where there is none', async () => {
  const f = fixture()
  f.envelope.config.apps = { 'a.one': {}, 'b.two': {}, 'c.three': {} }
  let shown = true
  function Harness() { const model = useDSControl(f.client, async () => true); return model.envelope && shown ? <ProfilePanel model={model} onEdit={() => {}} /> : null }
  const page = () => <PadProvider client={f.client}><Harness /></PadProvider>
  const view = render(page())
  await act(async () => f.initial())
  const asked = () => f.messages.map((m, i) => [m.type, m.payload.id, i] as const).filter(([type]) => type === 'getAppIcon')
  const answer = (url: string | null) => act(async () => { f.reply(asked().at(-1)![2], { url }) })
  const marks = () => [...view.container.querySelectorAll('.profile-entry')].map(row => row.querySelector('img')?.getAttribute('src') ?? row.querySelector('.profile-app-mark')?.textContent)
  expect(asked().map(([, id]) => id)).toEqual(['a.one'])
  expect(marks().slice(1)).toEqual(['A', 'B', 'C'])
  await answer('data:image/png;base64,AAAA')
  await answer(null)
  await answer('data:image/png;base64,CCCC')
  expect(asked().map(([, id]) => id)).toEqual(['a.one', 'b.two', 'c.three'])
  expect(marks().slice(1)).toEqual(['data:image/png;base64,AAAA', 'B', 'data:image/png;base64,CCCC'])
  // Away and back: the icons are there at once.
  shown = false; view.rerender(page()); shown = true; view.rerender(page())
  expect(marks().slice(1)).toEqual(['data:image/png;base64,AAAA', 'B', 'data:image/png;base64,CCCC'])
  expect(asked()).toHaveLength(3)
  view.unmount(); f.client.dispose()
})
