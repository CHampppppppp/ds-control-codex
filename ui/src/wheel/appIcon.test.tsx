// X1 (issue #12): a droplet that opens an App takes the App's own icon. Choosing the App asks native for the icon
// (`wheelAppIcon`), and the picture shows where the droplet's icon always shows; the default symbol gives way (TB-04), a picture imported
// by hand stays, and a target that is no App (native answers no path) changes nothing.
import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { PadProvider } from '../pad/PadLayer'
import { fixture } from '../test/setup'
import { t } from '../i18n'
import { WheelView, isAppIcon } from './WheelView'

describe('an App\'s own icon on its droplet (X1)', () => {
  it('only native\'s App pictures count as App icons', () => {
    expect(isAppIcon('assets/wheel/app-com-apple-finder.png')).toBe(true)
    expect(isAppIcon('assets/wheel/my-icon.svg')).toBe(false)
  })

  it('choosing the App to open puts its icon on the droplet', async () => {
    const f = fixture()
    function Harness() { const model = useDSControl(f.client, async () => true); return model.envelope ? <WheelView model={model} client={f.client} /> : null }
    const view = render(<PadProvider client={f.client}><Harness /></PadProvider>)
    await act(async () => f.initial())
    const empty = view.container.querySelector<HTMLButtonElement>('.wheel-slot[data-empty]')!
    act(() => { fireEvent.click(empty) })
    act(() => { fireEvent.click(screen.getByRole('radio', { name: t('wheel.kind.open.name') })) })
    const asked = () => f.messages.map((m, i) => [m, i] as const).filter(([m]) => m.type === 'wheelAppIcon')
    // A website: native has no icon for it; nothing changes.
    act(() => { fireEvent.change(screen.getByRole('textbox', { name: t('wheel.open.target.field.label') }), { target: { value: 'www.example.com' } }) })
    expect(asked().at(-1)?.[0].payload).toEqual({ target: 'www.example.com' })
    await act(async () => f.reply(asked().at(-1)![1], { path: null }))
    expect(view.container.querySelector('.wheel-icon img')).toBeNull()
    // An App: its icon.
    act(() => { fireEvent.change(screen.getByRole('textbox', { name: t('wheel.open.target.field.label') }), { target: { value: 'com.apple.finder' } }) })
    expect(asked().at(-1)?.[0].payload).toEqual({ target: 'com.apple.finder' })
    await act(async () => f.reply(asked().at(-1)![1], { path: 'assets/wheel/app-com-apple-finder.png', url: 'data:image/png;base64,AAAA' }))
    const icon = view.container.querySelector<HTMLButtonElement>('.wheel-icon')!
    expect(icon.getAttribute('aria-label')).toBe(t('wheel.icon.image.label', { image: 'assets/wheel/app-com-apple-finder.png' }))
    expect(icon.querySelector('img')?.getAttribute('src')).toBe('data:image/png;base64,AAAA')
    view.unmount(); f.client.dispose()
  })
})
