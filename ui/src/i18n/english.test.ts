// TASTE-703 · 英文词典。切到英文以后不能漏出中文（反过来，中文里的英文由 rules/words.test.ts 管）。
//   • en.json 里一个汉字也没有（语言自己的名字「中文」除外）；
//   • en.json 只有中文词典里有的键；
//   • 中文词典里的每个键都要有英文（2026-12-04 补齐后改回拦截）：加中文键时同时加英文；
//   • 补齐了，英文才会被选上（`isComplete`），整个界面不再有汉字。
import { describe, expect, it } from 'vitest'
import { isComplete, pickLanguage, preferredLanguages, sourceLanguage, tables } from '.'

const en = tables.en, zh = tables[sourceLanguage]
const han = /[㐀-鿿豈-﫿　-〿！-｠]/
/** A language's own name is written in it, whatever the interface's language. */
const endonyms = new Set(['app.config.appearance.language.zh.name', 'app.installer.language.zh.action'])
/** The source keys en.json lacks. None may be missing: a new Chinese key comes with its English. */
const missing = () => Object.keys(zh).filter(key => !key.includes('#') && !(key in en))

describe('English dictionary (TASTE-703)', () => {
  it('has no Chinese in it', () => {
    const leaks = Object.entries(en).filter(([key, value]) => !endonyms.has(key) && han.test(value)).map(([key, value]) => `${key}: ${value}`)
    expect(leaks, '英文词典里有中文：译成英文').toEqual([])
  })
  it('has only keys the Chinese dictionary has', () => {
    expect(Object.keys(en).filter(key => !(key.split('#')[0] in zh)), '中文词典里没有这个键：删掉，或先加中文').toEqual([])
  })
  it('has every key the Chinese dictionary has, so English can be chosen', () => {
    expect(missing(), '英文词典缺这些键：加中文键时同时加英文（locales/en.json）').toEqual([])
    expect(isComplete(en)).toBe(true)
  })
  it('a locked language comes first, and one that is not complete falls back along the system\'s', () => {
    expect(preferredLanguages('en', ['zh-Hans-CN'])).toEqual(['en', 'zh-Hans-CN'])
    expect(preferredLanguages('system', ['en-US'])).toEqual(['en-US'])
    expect(preferredLanguages(null, ['en-US'])).toEqual(['en-US'])
    expect(pickLanguage(preferredLanguages('en', ['zh-Hans-CN']), [sourceLanguage])).toBe(sourceLanguage)
    expect(pickLanguage(preferredLanguages('zh-Hans', ['en-US']), [sourceLanguage, 'en'])).toBe(sourceLanguage)
    expect(pickLanguage(preferredLanguages('en', ['zh-Hans-CN']), [sourceLanguage, 'en'])).toBe('en')
  })
})
