// The keys page takes □ for its layer (usePadButton): Swift hears the claim while the page is up, the press comes back
// as `padButton`, the newest claim wins, and the button is given back when the page goes.
import { act, render } from '@testing-library/react'
import { useState } from 'react'
import { describe, expect, it } from 'vitest'
import { fixture } from '../test/setup'
import { PadProvider, usePadButton } from './PadLayer'

function Taker({ name, presses }: { name: string; presses: string[] }) {
  usePadButton('square', () => presses.push(name))
  return null
}
function Pages({ presses }: { presses: string[] }) {
  const [inner, setInner] = useState(true)
  return <><Taker name="外" presses={presses} />{inner && <Taker name="里" presses={presses} />}<button onClick={() => setInner(false)}>关</button></>
}
const claims = (messages: { type: string; payload: Record<string, unknown> }[]) => messages.filter(message => message.type === 'padClaim').map(message => message.payload.buttons)

describe('usePadButton', () => {
  it('claims □ while mounted, hands the press to the newest claim, gives it back when the last one goes', () => {
    const f = fixture(), presses: string[] = []
    const view = render(<PadProvider client={f.client}><Pages presses={presses} /></PadProvider>)
    expect(claims(f.messages).at(-1)).toEqual(['square'])
    const press = () => act(() => f.client.receive({ version: 1, type: 'padButton', payload: { button: 'square' } }))
    press()
    expect(presses, 'not in the interface mode yet').toEqual([])
    act(() => f.client.receive({ version: 1, type: 'padMode', payload: { active: true, surface: 'window', swapConfirm: false } }))
    press()
    expect(presses).toEqual(['里'])
    act(() => view.getByRole('button', { name: '关' }).click())
    press()
    expect(presses).toEqual(['里', '外'])
    act(() => f.client.receive({ version: 1, type: 'padButton', payload: { button: 'cross' } }))
    expect(presses, 'only the buttons a page may take').toEqual(['里', '外'])
    view.unmount()
    expect(claims(f.messages).at(-1)).toEqual([])
    f.client.dispose()
  })
})
