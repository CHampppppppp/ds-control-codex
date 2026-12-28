// SETTINGS-REACH: what the other computer asks for is copied with one press: this computer's address, and the passphrase,
// which the page only asks the native side for when its button is pressed. HOP-WHEEL: the computers are rows and a wheel.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import type { Handoff, HopComputer } from '../contracts'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { HandoffPanel } from './HandoffPanel'

const realNavigator = navigator
afterEach(() => { vi.stubGlobal('navigator', realNavigator) })

const computer = (key: string, slot: HopComputer['slot'], more: Partial<HopComputer> = {}): HopComputer =>
  ({ key, name: key || 'Air', named: false, symbol: key ? 'laptop' : 'house', slot, own: !key, online: !key, here: !key, ...more })
const three = [computer('', 'up'), computer('10.0.0.2', 'upRight', { name: 'Mini', online: true }), computer('10.0.0.3', 'down', { name: 'Desk', named: true, problem: 'refused' })]
const sentOf = (list: HopComputer[]) => list.map(({ key, name, named, symbol, slot }) => ({ key, name: named ? name : null, symbol, slot }))

async function open(handoff: Partial<Handoff>, sure = true) {
  const f = fixture(), asked = vi.fn(async () => sure)
  f.snapshot.handoff = { enabled: true, edge: 'right', peer: null, target: 'local', addresses: ['192.168.1.5'], computers: three, ...handoff }
  function Page() { return <HandoffPanel model={useDSControl(f.client, asked)} /> }
  render(<PadProvider client={f.client}><Page /></PadProvider>)
  await act(async () => f.initial())
  const sent = (type: string) => f.messages.map(message => message.type).lastIndexOf(type)
  const payload = (type: string) => f.messages[sent(type)].payload
  const answer = (type: string, handoff: Partial<Handoff> = {}) => act(async () => f.reply(sent(type), { ...f.snapshot.handoff!, ...handoff }))
  return { f, sent, payload, answer, asked }
}
const press = (name: string) => act(async () => { fireEvent.click(screen.getByRole('button', { name })) })
const place = (slot: string) => act(async () => { fireEvent.click(document.querySelector(`.wheel-slot[data-slot="${slot}"]`)!) })
const type = (label: string, value: string) => act(async () => { fireEvent.change(screen.getByRole('textbox', { name: label }), { target: { value } }) })
const copyPhrase = `${t('action.copy.action')} ${t('handoff.passphrase.label')}`

it('copies the address, and shows or copies the stored passphrase only when asked', async () => {
  const writeText = vi.fn(() => Promise.resolve())
  vi.stubGlobal('navigator', Object.assign(Object.create(navigator), { clipboard: { writeText } }))
  const { f, sent } = await open({})
  await press(`${t('action.copy.action')} 192.168.1.5`)
  expect(writeText).toHaveBeenLastCalledWith('192.168.1.5')
  expect(sent('handoffPassphrase')).toBe(-1)
  await press(copyPhrase)
  await act(async () => f.reply(sent('handoffPassphrase'), { passphrase: 'abcde-fghjk' }))
  expect(writeText).toHaveBeenLastCalledWith('abcde-fghjk')
  expect(screen.queryByText('abcde-fghjk')).toBeNull()
  await press(t('handoff.show.action'))
  await act(async () => f.reply(sent('handoffPassphrase'), { passphrase: 'abcde-fghjk' }))
  expect(screen.getByText('abcde-fghjk')).toBeTruthy()
  f.client.dispose()
})

it('says who is left behind before another passphrase is used, and changes nothing without a yes', async () => {
  const { f, sent, asked } = await open({}, false)
  await press(t('handoff.change.label'))
  await press(t('handoff.generate.action'))
  await press(t('handoff.change.action'))
  expect(asked).toHaveBeenCalledWith(t('handoff.change.question', { count: 2 }))
  expect(sent('setHandoff')).toBe(-1)
  f.client.dispose()
})

it('adds a computer on the empty place pressed, and removes one', async () => {
  const { f, payload, answer } = await open({})
  await place('downLeft')
  const add = () => screen.getByRole('button', { name: t('action.add.action') }) as HTMLButtonElement
  await type(t('handoff.host.label'), '192.168.1.5')
  expect(add().disabled).toBe(true)
  expect(screen.getByText(t('handoff.host.own.error'))).toBeTruthy()
  await type(t('handoff.host.label'), '10.0.0.2, 10.0.0.4 10.0.0.5')
  await press(t('action.add.action'))
  expect(payload('setComputers')).toEqual({ computers: [...sentOf(three), { key: '10.0.0.4', name: null, symbol: 'laptop', slot: 'downLeft' }, { key: '10.0.0.5', name: null, symbol: 'laptop', slot: null }] })
  await answer('setComputers')
  await place('down')
  await press(`${t('action.delete.action')} Desk`)
  expect(payload('setComputers')).toEqual({ computers: sentOf(three.slice(0, 2)) })
  await answer('setComputers', { computers: three.slice(0, 2) })
  expect(screen.queryByRole('button', { name: 'Desk' })).toBeNull()
  f.client.dispose()
})

it('moves a computer picked up in its layer: a taken place trades', async () => {
  const { f, sent, payload } = await open({})
  await place('upRight')
  await press(t('handoff.computer.move.action'))
  expect(document.activeElement).toBe(document.querySelector('.wheel-slot[data-slot="upRight"]'))
  expect(sent('setComputers')).toBe(-1)
  await place('up')
  expect(payload('setComputers')).toEqual({ computers: sentOf([{ ...three[0], slot: 'upRight' }, { ...three[1], slot: 'up' }, three[2]]) })
  f.client.dispose()
})
