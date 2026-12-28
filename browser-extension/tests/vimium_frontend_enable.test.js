// DS Control (TSK-VIMIUM): checkIfEnabledForUrl in content_scripts/vimium_frontend.js no longer
// throws when the frame is outside any tab (empty reply) or the extension context is gone.
// The function is taken from the real source and run against stubs.
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it, vi } from 'vitest'

const source = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../content_scripts/vimium_frontend.js'), 'utf8')
const start = source.indexOf('async function checkIfEnabledForUrl()')
const body = source.slice(start, source.indexOf('\n}\n', start) + 2)

const load = ({ sendMessage, unloaded = false }) => {
  const state = {}
  const env = {
    chrome: { runtime: { sendMessage } },
    Settings: { isLoaded: () => true, onLoaded: async () => {} },
    Utils: {},
    HUD: { hide: vi.fn() },
    globalThis: state,
    extensionHasBeenUnloaded: () => unloaded,
    unloadSpy: vi.fn(),
  }
  // isEnabledForUrl, normalMode, installModes and onUnload mirror the real script's module scope.
  const run = new Function(...Object.keys(env), 'state', `
    let isEnabledForUrl = true
    let normalMode = null
    const installModes = () => { normalMode = { setPassKeys: (k) => { state.passKeys = k } } }
    const onUnload = () => { unloadSpy(); isEnabledForUrl = false }
    ${body}
    return checkIfEnabledForUrl().finally(() => { state.isEnabledForUrl = isEnabledForUrl })
  `)
  return { state, env, run: () => run(...Object.values(env), state) }
}

describe('checkIfEnabledForUrl', () => {
  it('keeps the normal enable logic for a tab', async () => {
    for (const enabled of [true, false]) {
      const { state, env, run } = load({ sendMessage: async () => ({ isEnabledForUrl: enabled, passKeys: '', frameId: 3 }) })
      await run()
      expect(state.isEnabledForUrl).toBe(enabled)
      expect(state.frameId).toBe(3)
      expect(state.passKeys).toBe('')
      expect(env.HUD.hide).toHaveBeenCalledTimes(enabled ? 0 : 1)
    }
  })

  it('stays off without throwing when the frame is outside any tab (empty reply)', async () => {
    const { state, run } = load({ sendMessage: async () => null })
    await expect(run()).resolves.toBeUndefined()
    expect(state.isEnabledForUrl).toBe(false)
  })

  it('unloads instead of throwing when the extension context is gone', async () => {
    const { state, env, run } = load({ sendMessage: async () => { throw new Error('Extension context invalidated.') }, unloaded: true })
    await expect(run()).resolves.toBeUndefined()
    expect(env.unloadSpy).toHaveBeenCalledOnce()
    expect(state.isEnabledForUrl).toBe(false)
  })

  it('still reports other failures', async () => {
    const { run } = load({ sendMessage: async () => { throw new Error('boom') } })
    await expect(run()).rejects.toThrow('boom')
  })
})
