import { afterEach, describe, expect, it } from 'vitest'
import { completeLanguages, isComplete, pickLanguage, setLanguage, sourceLanguage, tables, translate } from './index'

describe('translate', () => {
  const zh = tables[sourceLanguage] as Record<string, string>
  afterEach(() => { setLanguage(sourceLanguage); for (const key of Object.keys(zh)) if (key.startsWith('test.')) delete zh[key]; delete tables.xx })

  it('fills placeholders and leaves unknown ones as written', () => {
    zh['test.greeting.label'] = '你好，{name}（{seconds} 秒）'
    expect(translate('test.greeting.label', { name: '小明', seconds: 3 })).toBe('你好，小明（3 秒）')
    expect(translate('test.greeting.label', { name: '小明' })).toBe('你好，小明（{seconds} 秒）')
  })
  it('falls back to Chinese for a key the language lacks, and to the key itself when nobody has it', () => {
    zh['test.only.label'] = '只有中文'; zh['test.both.label'] = '中文'
    tables.xx = { 'test.both.label': 'Other' }
    setLanguage('xx')
    expect(translate('test.both.label')).toBe('Other')
    expect(translate('test.only.label')).toBe('只有中文')
    expect(translate('test.nowhere.label')).toBe('test.nowhere.label')
  })
  it('picks the plural form by count where the language has one', () => {
    zh['test.items.label'] = '{count} 项'
    tables.en = { ...tables.en, 'test.items.label': '{count} items', 'test.items.label#one': '{count} item' }
    setLanguage('en')
    expect([0, 1, 2].map(count => translate('test.items.label', { count }))).toEqual(['0 items', '1 item', '2 items'])
    setLanguage(sourceLanguage)
    expect(translate('test.items.label', { count: 1 })).toBe('1 项')
    for (const key of Object.keys(tables.en)) if (key.startsWith('test.')) delete (tables.en as Record<string, string>)[key]
  })
  it.each([
    [['en-US', 'zh-CN'], ['zh-Hans', 'en'], 'en'],
    [['zh-CN'], ['zh-Hans', 'en'], 'zh-Hans'],
    [['zh-Hans-CN'], ['zh-Hans', 'en'], 'zh-Hans'],
    [['fr-FR', 'en-GB'], ['zh-Hans', 'en'], 'en'],
    [['ja-JP'], ['zh-Hans', 'en'], 'zh-Hans'],
    [[], ['zh-Hans', 'en'], 'zh-Hans'],
  ])('pickLanguage(%j) from %j is %s', (preferred, available, expected) => {
    expect(pickLanguage(preferred, available)).toBe(expected)
  })
})

describe('a partial language is never picked', () => {
  // A Mac whose first language is en-CN, with an English file that has only some keys: everything stays Chinese
  // (2026-11-26: the confirmation and reset texts came up in English among Chinese ones).
  it('needs every source key; a missing plural form is fine', () => {
    const source = { 'a.label': '甲', 'b.label': '乙', 'a.label#one': 'x' }
    expect(isComplete({ 'a.label': 'A' }, source)).toBe(false)
    expect(isComplete({ 'a.label': 'A', 'b.label': 'B' }, source)).toBe(true)
  })
  it('offers only complete languages to pickLanguage', () => {
    const offered = completeLanguages()
    expect(offered).toContain(sourceLanguage)
    for (const name of offered) expect(isComplete(tables[name])).toBe(true)
    if (!offered.includes('en')) expect(pickLanguage(['en-CN', 'zh-Hans-CN'])).toBe(sourceLanguage)
  })
})
