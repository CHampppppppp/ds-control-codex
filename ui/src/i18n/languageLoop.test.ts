// TASTE-703 (fix-language-loop): rc1 flickered for ever after 设置 › 语言 › 中文 on an English Mac. The App's page keeps
// no web storage between loads, so every start was in the system's language, saw the lock, and started again. Here the
// page starts as the App starts it: no storage, a fresh module, the window's word in `window.__dsControlLanguage`.
import { afterEach, describe, expect, it, vi } from 'vitest'

type Handed = { lock: string; asked: string | null }
const holder = globalThis as { __dsControlLanguage?: Handed }

/** A new page: the i18n module evaluated afresh, with what the window handed it (or nothing, as in a browser). */
async function start(handed?: Handed) {
  vi.resetModules()
  if (handed) holder.__dsControlLanguage = handed; else delete holder.__dsControlLanguage
  return import('./index')
}

describe('the language lock across a restart, with no web storage', () => {
  afterEach(() => { delete holder.__dsControlLanguage; vi.restoreAllMocks() })

  it('has no storage to lean on here, as in the App', () => {
    expect(globalThis.localStorage).toBeUndefined()   // jsdom in these tests, and the App's non-persistent page alike
    expect(navigator.languages[0]).toMatch(/^en/)       // an English Mac
  })

  it('locks to 中文 on an English Mac: asks once, then starts in Chinese and does not ask again', async () => {
    // First start, as the App opened it before the lock: English, nothing asked.
    const first = await start({ lock: 'system', asked: null })
    expect(first.currentLanguage()).toBe('en')
    const went: string[] = []
    expect(first.lockLanguage('zh-Hans')).toBe(true)
    expect(first.restartInLanguage('zh-Hans', address => went.push(address))).toBe(true)
    expect(went).toHaveLength(1)
    expect(new URL(went[0]).searchParams.get('language')).toBe('zh-Hans')

    // The window starts a new page and tells it the lock it asked for.
    const second = await start({ lock: 'zh-Hans', asked: 'zh-Hans' })
    expect(second.currentLanguage()).toBe('zh-Hans')
    expect(second.lockLanguage('zh-Hans')).toBe(false)   // nothing to do: no second start
  })

  it('never starts a second time for the same lock, even if the new page still shows another language', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => undefined)
    // The window's word was lost or wrong (a configuration read from elsewhere): the page is still in English.
    const page = await start({ lock: 'system', asked: 'zh-Hans' })
    expect(page.currentLanguage()).toBe('en')
    const go = vi.fn()
    expect(page.lockLanguage('zh-Hans')).toBe(true)
    expect(page.restartInLanguage('zh-Hans', go)).toBe(false)
    expect(go).not.toHaveBeenCalled()
    expect(error).toHaveBeenCalledOnce()
  })

  it('a later change to another lock may start again, once', async () => {
    const page = await start({ lock: 'zh-Hans', asked: 'zh-Hans' })
    const go = vi.fn()
    expect(page.lockLanguage('en')).toBe(true)
    expect(page.restartInLanguage('en', go)).toBe(true)
    expect(page.restartInLanguage('system', go)).toBe(true)
    expect(go).toHaveBeenCalledTimes(2)
  })

  it('in a browser (the preview), the address it started again at is what it remembers', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => undefined)
    window.history.replaceState(null, '', '/preview.html?language=zh-Hans')
    try {
      const page = await start()
      expect(page.currentLanguage()).toBe('zh-Hans')
      const go = vi.fn()
      expect(page.restartInLanguage('zh-Hans', go)).toBe(false)
      expect(go).not.toHaveBeenCalled()
      expect(error).toHaveBeenCalledOnce()
    } finally { window.history.replaceState(null, '', '/') }
  })
})
