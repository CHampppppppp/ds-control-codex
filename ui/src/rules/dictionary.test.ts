// UNIFY: the dictionary checks of docs/ui-rules.md §文字. They are what a translator runs to see what is missing.
import { describe, expect, it } from 'vitest'
import { sourceLanguage, tables } from '../i18n'
import { directKeys, files, keyFamilies, keyLiterals, pageFiles, read, repo, swiftFiles, withoutComments } from './scan'
import { join } from 'node:path'
import { readdirSync } from 'node:fs'
import { sentences } from '../blocks/context'

const source = tables[sourceLanguage]
const keys = Object.keys(source)
const code = [...pageFiles(), ...swiftFiles(), ...files(join(repo, 'scripts'), ['.swift', '.ps1', '.cs'])].map(path => withoutComments(read(path)))
const literals = new Set(code.flatMap(text => [...keyLiterals(text)]))
const families = [...new Set(code.flatMap(text => [...keyFamilies(text)]))]
const direct = new Set(code.flatMap(text => [...directKeys(text)]))
const base = (key: string) => key.split(/[@#]/)[0]
const placeholders = (text: string) => [...text.matchAll(/\{(\w+)\}/g)].map(match => match[1]).sort().join(',')
describe('locales (docs/ui-rules.md §文字)', () => {
  it('has every key the code asks for', () => {
    expect([...direct].filter(key => !(key in source)), '在 locales/zh-Hans.json 里补上这些 key').toEqual([])
    expect(families.filter(family => !keys.some(key => key.startsWith(`${family}.`))), '这些 t.of / L10n.of 的前缀在字典里一个 key 都没有').toEqual([])
  })
  it('has no key nobody uses', () => {
    const used = (key: string) => literals.has(base(key)) || families.some(family => base(key).startsWith(`${family}.`))
    expect(keys.filter(key => !used(key)), '没有代码用到：从 locales/*.json 里删掉').toEqual([])
  })
  // JSON.parse keeps the last of two equal keys without a word, so a merge that brings a key twice silently changes the
  // text (`combos.key.empty.hint` in en.json, 2026-12-04). Read the files as text: every string in order, a key is
  // one followed by a colon.
  it('has no key twice in any dictionary', () => {
    const locales = join(repo, 'locales')
    const twice = readdirSync(locales).filter(name => name.endsWith('.json')).flatMap(name => {
      const seen = new Set<string>()
      return [...read(join(locales, name)).matchAll(/"((?:[^"\\]|\\.)*)"\s*(:?)/g)].filter(([, , colon]) => colon)
        .map(([, key]) => key).filter(key => seen.has(key) || !seen.add(key)).map(key => `${name}: ${key}`)
    })
    expect(twice, '同一本字典里同一个 key 出现了两次：删掉一条（JSON 只认后一条）').toEqual([])
  })
  // R3-16: Agent is kept as it is (design.md §3.8); 「智能体」 is the old translation and must not come back.
  it('says Agent, not 智能体', () => {
    expect(keys.filter(key => source[key].includes('智能体')), '「智能体」改回 Agent（design.md §3.8）').toEqual([])
  })
  // M1 (issues #20, #28): the built-in action is called by the page's name (随手记), not 「录音」, in every language,
  // so it is found where it is set up.
  it.each(Object.keys(tables))('%s: the memo action is named after the memo page', language => {
    const table = tables[language]
    expect(table['app.config.catalog.memo_record.name'].startsWith(table['memo.title'])).toBe(true)
  })
  it('names keys by place, ending in what the text is for', () => {
    expect(keys.filter(key => !/^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9_-]+)+(@(mac|win))?(#(zero|one|two|few|many|other))?$/.test(key))).toEqual([])
  })
  it('keeps what the context panel says about an item (`….about.hint`) to one sentence (TASTE-205)', () => {
    expect(keys.filter(key => key.endsWith('.about.hint') && sentences(source[key]) > 1), '情境面板的说明至多一句').toEqual([])
  })
  it('does not show internal names', () => {
    expect(keys.filter(key => /system_wheel|wheel-\d|[a-z]+_[a-z]+:|\bCFG-|\bTSK-|\$\./.test(source[key]))).toEqual([])
  })
  it.each(Object.keys(tables).filter(language => language !== sourceLanguage))('%s: same placeholders, no unknown keys', language => {
    const table = tables[language]
    expect(Object.keys(table).filter(key => !(base(key) in source)), `${language}.json 里有中文字典没有的 key`).toEqual([])
    expect(Object.keys(table).filter(key => source[base(key)] !== undefined && placeholders(table[key]) !== placeholders(source[base(key)])), '占位符和中文不一致').toEqual([])
    // A report for translators, not a failure.
    const missing = keys.filter(key => !key.includes('#') && !(key in table))
    console.info(`[locales] ${language}: ${keys.length - missing.length}/${keys.length} translated${missing.length ? `; missing ${missing.length}: ${missing.slice(0, 20).join(', ')}${missing.length > 20 ? ' …' : ''}` : ''}`)
  })
})
