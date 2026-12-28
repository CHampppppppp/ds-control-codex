// TASTE-704: every error is 「发生了什么 + 怎么办」 (docs/ui-rules.md §文字). Any error without a next step fails
// (RULES-DEBT removed the emptied errors-pending.json).
import { describe, expect, it } from 'vitest'
import { sourceLanguage, tables } from '../i18n'
import { hasNextStep, isError } from './errors'

const source = tables[sourceLanguage] as Record<string, string>
const bare = new Set(Object.entries(source).filter(([key, text]) => isError(key) && !hasNextStep(text)).map(([key]) => key))

describe('locales: 错误要说怎么办 (docs/ui-rules.md §文字)', () => {
  it('no error stops at what happened', () => {
    const fresh = [...bare].map(key => `${key}: ${source[key]}`)
    expect(fresh, '违反 docs/ui-rules.md §文字：错误写成「发生了什么 + 怎么办」，补上下一步（请重试、请改…、到…打开）').toEqual([])
  })
  it('reads a next step the way the rule means', () => {
    expect(hasNextStep('保存失败，请重试')).toBe(true)
    expect(hasNextStep('名字超过 40 个字，删短一些')).toBe(true)
    expect(hasNextStep('读取失败（错误码 {code}）')).toBe(false)
    expect(hasNextStep('{path}：{message}'), 'a frame: its parts say what to do').toBe(true)
    expect(hasNextStep('{path}：未知动作')).toBe(false)
  })
})
