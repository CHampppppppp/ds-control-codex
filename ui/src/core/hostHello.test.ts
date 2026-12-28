// XP-117: the bridge's one source and the handshake.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { bridgeAssetBase, bridgeCapabilities, bridgeContract, bridgeEvents, bridgeRequests, hostKeyLabels, hostLayouts } from '../contracts/bridge.generated'
import { applyHello, connectHostHello, helloFor, hostCan, hostHello, parseHello } from './hostHello'
import { hostCapLabel, hostSystem, setHostSystem } from './hostKeys'

const source = JSON.parse(readFileSync(join(__dirname, '..', '..', '..', 'contracts', 'bridge.json'), 'utf8'))

afterEach(() => setHostSystem('mac'))

describe('contracts/bridge.json', () => {
  it('is what the generated tables say', () => {
    expect(bridgeContract).toBe(source.contract)
    expect(bridgeAssetBase).toBe(source.assetBase)
    expect(bridgeEvents).toEqual(source.events)
    expect(bridgeCapabilities).toEqual(Object.keys(source.capabilities))
    expect(hostLayouts).toEqual(source.layouts)
    expect(hostKeyLabels).toEqual(source.keyLabels)
    expect(bridgeRequests).toEqual(source.requests)
  })
  it('has the handshake', () => {
    expect(bridgeRequests.hello).toEqual({ domain: 'Hello', required: [], optional: ['contract'] })
  })
})

describe('hello', () => {
  it('reads each system the way BridgeContract.hello answers it', () => {
    const mac = helloFor('mac', { 'audio.virtualMic': true })
    expect(mac.capabilities).toEqual({ 'keys.system': false, 'keys.fn': true, 'audio.virtualMic': true, 'input.elevatedTargets': false })
    expect(mac.keys).toMatchObject({ layout: 'apple-ansi', labels: { PrimaryLeft: '⌘', AltLeft: '⌥', Fn: 'fn' } })
    const win = helloFor('win')
    expect(win.capabilities['keys.system']).toBe(true)
    expect(win.capabilities['keys.fn']).toBe(false)
    expect(win.keys.labels.PrimaryLeft).toBe('Ctrl')
    expect(win.keys.labels.Fn).toBeUndefined()
  })
  it('drops a malformed answer whole and ignores capabilities it does not know', () => {
    expect(parseHello(null)).toBeNull()
    expect(parseHello({ ...helloFor('mac'), variant: 'linux' })).toBeNull()
    expect(parseHello({ ...helloFor('mac'), keys: { layout: 'x', labels: { A: 1 } } })).toBeNull()
    expect(parseHello({ ...helloFor('win'), capabilities: { 'keys.fn': false, 'made.up': true } })?.capabilities).toEqual({ 'keys.fn': false })
  })
  it('sets the key catalog to the host system', () => {
    applyHello(helloFor('win'))
    expect(hostSystem()).toBe('win')
    expect(hostCapLabel(55, '⌘')).toBe('Ctrl')
    expect(hostHello()?.variant).toBe('win')
    expect(hostCan('keys.system')).toBe(true)
    expect(hostCan('audio.virtualMic')).toBe(false)
  })
  it('asks when the host is there and again when it comes back; a host without the handshake leaves the defaults', async () => {
    const asked: unknown[] = []
    let listener: (active: boolean) => void = () => {}
    let answer: () => Promise<unknown> = () => Promise.reject(new Error('UNKNOWN_TYPE'))
    const bridge = {
      isActive: true,
      request: <T,>(type: string, payload?: object) => { asked.push([type, payload]); return answer() as Promise<T> },
      subscribeActivity: (next: (active: boolean) => void) => { listener = next; return () => {} },
    }
    connectHostHello(bridge)
    await Promise.resolve(); await Promise.resolve()
    expect(asked).toEqual([['hello', { contract: bridgeContract }]])
    expect(hostSystem()).toBe('mac')
    answer = () => Promise.resolve(helloFor('win'))
    listener(false); listener(true)
    await Promise.resolve(); await Promise.resolve()
    expect(asked).toHaveLength(2)
    expect(hostSystem()).toBe('win')
  })
})
