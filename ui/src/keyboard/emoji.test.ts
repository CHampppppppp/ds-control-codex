import { describe, expect, it } from 'vitest'
import zh from '../../../locales/zh-Hans.json'
import en from '../../../locales/en.json'
import { emojiColumns, emojiSections, rowsOf, sectionOf } from './emoji'

describe('KBD-SHIFT: the emoji data', () => {
  const all = emojiSections.flatMap(section => section.emoji)
  it('about 300 common emoji in 6–8 categories, each once', () => {
    expect(emojiSections.length).toBeGreaterThanOrEqual(6); expect(emojiSections.length).toBeLessThanOrEqual(8)
    expect(all.length).toBeGreaterThanOrEqual(280); expect(all.length).toBeLessThanOrEqual(340)
    expect(new Set(all).size).toBe(all.length)
  })
  it('each is one character as a person sees it (one grapheme), with no letters or digits', () => {
    const graphemes = new Intl.Segmenter('en', { granularity: 'grapheme' })
    for (const emoji of all) {
      expect([...graphemes.segment(emoji)].length, emoji).toBe(1)
      expect(/\p{Extended_Pictographic}/u.test(emoji), emoji).toBe(true)
    }
  })
  it('a category fits three rows of the page', () => {
    for (const section of emojiSections) expect(rowsOf(section.emoji).length, section.id).toBeLessThanOrEqual(3)
    expect(rowsOf([1, 2, 3], 2)).toEqual([[1, 2], [3]]); expect(emojiColumns).toBe(14)
  })
  it('every category has a name in both dictionaries', () => {
    for (const { id } of emojiSections) {
      expect(zh, id).toHaveProperty([`keyboard.floating.emoji.${id}.name`])
      expect(en, id).toHaveProperty([`keyboard.floating.emoji.${id}.name`])
    }
  })
  it('finds an emoji’s category', () => {
    expect(sectionOf('😀')).toBe(0); expect(sectionOf('🍕')).toBe(emojiSections.findIndex(s => s.id === 'food')); expect(sectionOf('a')).toBe(-1)
  })
})
