// TASTE-104: design.md §3.8 / docs/ui-rules.md §译名 — interface text keeps product, system and key names in the
// original and says everything else in Chinese. Any key with a word left fails: RULES-DEBT emptied and removed the
// pending list.
import { describe, expect, it } from 'vitest'
import { sourceLanguage, tables } from '../i18n'
import { foreignWords, isInterface, translations } from './words'

const source = tables[sourceLanguage]
const found = new Map(Object.entries(source).filter(([key]) => isInterface(key)).map(([key, value]) => [key, foreignWords(value)] as const).filter(([, words]) => words.length))
const advice = (word: string) => translations[word] ? `${word} → ${translations[word]}` : `${word} → 中文；是产品名、系统名或按键名就加进 ui/src/rules/words.ts 的 keep`

describe('locales: 译名 (docs/ui-rules.md §译名)', () => {
  it('no interface key has an English word', () => {
    const fresh = [...found].map(([key, words]) => `${key}: ${[...new Set(words)].map(advice).join('；')}`)
    expect(fresh, '违反 docs/ui-rules.md §译名：界面文字里只留产品名、系统名、按键名的原文').toEqual([])
  })
  it('reads words the way the rule means', () => {
    expect(foreignWords('全局 Profile，在 {app} 里')).toEqual(['Profile'])
    expect(foreignWords('按 L1 + R2，打开 App 的设置；Ctrl+C 复制')).toEqual([])
    expect(foreignWords('仓库主页，如 https://github.com/owner/repo，存成 config.json')).toEqual([])
    expect(foreignWords('选 DS Control 的 DualSense，用 dsctl 查')).toEqual([])
    expect(foreignWords('需要「true」或「false」；--side 写「l2」')).toEqual([])
    expect(foreignWords('「Profile」不是字面量')).toEqual(['Profile'])
  })
})
