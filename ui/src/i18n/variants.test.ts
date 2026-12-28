// XP-118: a system's own words. `key@mac` / `key@win` sit beside `key` in every dictionary; `t()` takes the host's
// (core/hostKeys, set by the `hello` handshake) before the neutral one, the way `#one` / `#other` work.
import { afterEach, describe, expect, it } from 'vitest'
import { limitOf, limitsBy, width } from '../../../scripts/check-locale-length.mjs'
import { hostVariants } from '../contracts/bridge.generated'
import { setHostSystem } from '../core/hostKeys'
import { setLanguage, sourceLanguage, tables, translate } from './index'

const variant = /^(.*)@([a-z]+)(#[a-z]+)?$/

describe('system variants in the dictionaries', () => {
  it.each(Object.keys(tables))('%s: every key with @mac has @win and the other way round, and the neutral key is there too', language => {
    const table = tables[language]
    const variants = Object.keys(table).map(key => key.match(variant)).filter(match => match !== null)
    expect(variants.filter(match => !hostVariants.includes(match[2] as never)).map(match => match[0]), '只有 @mac、@win').toEqual([])
    const partner = (match: RegExpMatchArray) => hostVariants.map(system => `${match[1]}@${system}${match[3] ?? ''}`)
    expect(variants.flatMap(match => partner(match).filter(key => !(key in table))), '每个 @mac 都要有 @win，反过来也一样').toEqual([])
    expect(variants.filter(match => !(match[1] in tables[sourceLanguage])).map(match => match[0]), '变体旁边要有不带系统的那条（中文词典里）').toEqual([])
  })
})

describe('translate with a system', () => {
  const zh = tables[sourceLanguage] as Record<string, string>
  afterEach(() => {
    setHostSystem('mac'); setLanguage(sourceLanguage)
    for (const table of [zh, tables.en as Record<string, string>]) for (const key of Object.keys(table)) if (key.startsWith('test.')) delete table[key]
  })

  it('takes the host system\'s words first, else the neutral key', () => {
    Object.assign(zh, { 'test.lock.hint': '锁屏时不动', 'test.lock.hint@mac': '锁屏时 Mac 不动', 'test.lock.hint@win': '锁屏时 Windows 不动', 'test.plain.hint': '中立' })
    expect(translate('test.lock.hint')).toBe('锁屏时 Mac 不动')
    setHostSystem('win')
    expect(translate('test.lock.hint')).toBe('锁屏时 Windows 不动')
    expect(translate('test.plain.hint')).toBe('中立')
  })
  it('stacks with plural forms and falls back language by language', () => {
    Object.assign(zh, { 'test.files.label': '{count} 个文件', 'test.files.label@win': '{count} 个 Windows 文件' })
    Object.assign(tables.en as Record<string, string>, {
      'test.files.label': '{count} files', 'test.files.label@win': '{count} Windows files', 'test.files.label@win#one': '{count} Windows file',
    })
    setHostSystem('win'); setLanguage('en')
    expect([1, 2].map(count => translate('test.files.label', { count }))).toEqual(['1 Windows file', '2 Windows files'])
    setHostSystem('mac')
    expect(translate('test.files.label', { count: 2 }), 'English has no @mac: its neutral key, not the Chinese variant').toBe('2 files')
  })
})

describe('the length script', () => {
  it('measures each variant against its key\'s limit', () => {
    const zhLimits = limitsBy['zh-Hans']
    expect(limitOf('keys.lock.hint@win', zhLimits)).toBe(zhLimits.hint)
    expect(limitOf('keys.lock.label@mac#one', zhLimits)).toBe(zhLimits.label)
    expect(width('锁屏时 Windows 不动')).toBe(10)
  })
})
