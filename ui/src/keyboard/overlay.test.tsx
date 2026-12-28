import { act, render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { FloatingKeyboard, homeCode, langCode, langKey, pageKey, type KeyboardApi, type KeyboardState, type KeyboardStep } from './overlay'
import { emojiCapCode, emojiCapLabel, emojiSections, recentBase, sectionBase } from './emoji'
import dictionary from '../../../locales/zh-Hans.json'
import { place } from '../pad/testLayout'

// Each cap in its row, 40px a key width, rows 45px apart (the real page lays them out with CSS).
function layout(root: HTMLElement) {
  root.querySelectorAll('.mac-keyboard-section').forEach((section, column) => {
    section.querySelectorAll('.mac-keyboard-keys').forEach((row, rowIndex) => {
      let left = column * 640
      row.querySelectorAll('.mac-keycap').forEach(cap => {
        const width = 40 * Number((cap as HTMLElement).style.flexGrow || 1)
        place(cap, left, rowIndex * 45, width - 4, 40); left += width
      })
    })
  })
}

describe('X2 floating keyboard', () => {
  it('is the Mac keyboard: the main block and the arrows, with fn as 中/英', () => {
    const { container } = render(<FloatingKeyboard />)
    const codes = [...container.querySelectorAll('button[data-code]')].map(cap => Number(cap.getAttribute('data-code')))
    expect(codes).toContain(0); expect(codes).toContain(55); expect(codes).toContain(126)
    expect(codes).not.toContain(89)   // the keypad stays in the picker
    act(() => { window.__dsKeyboard!.update({ open: true, shift: false, latched: [55], chinese: true, swapConfirm: false }) })
    expect(container.querySelector(`[data-code="${langCode}"]`)?.textContent).toBe('中')
    expect(container.querySelectorAll('[data-code="55"][aria-pressed="true"]').length).toBe(1)
    expect(container.querySelector('[data-code="54"]')?.getAttribute('aria-pressed')).toBe('false')
  })

  it('walks the caps by geometry and says where the focus is', () => {
    const { container } = render(<FloatingKeyboard />)
    layout(container)
    let step = window.__dsKeyboard!.home()
    expect(step).toMatchObject({ code: homeCode, wall: false })
    act(() => { step = window.__dsKeyboard!.move('right') })
    expect(step.code).toBe(4)   // G → H
    expect(container.querySelector('.is-focus')?.getAttribute('data-code')).toBe('4')
    act(() => { step = window.__dsKeyboard!.move('up') })
    expect(step.code).toBe(16)  // H → Y
    act(() => { window.__dsKeyboard!.focus(53) })
    act(() => { step = window.__dsKeyboard!.move('up') })
    expect(step).toMatchObject({ code: 53, wall: true })   // esc is on the top row
    expect(step.pan).toBe(0)
    act(() => { window.__dsKeyboard!.focus(122) })
    expect(window.__dsKeyboard!.focus(999).code).toBe(122)   // no such cap: the focus stays
  })

  describe('KBD-SHIFT: the visible shift', () => {
    const base: KeyboardState = { open: true, shift: false, latched: [], chinese: false, swapConfirm: false }
    const cap = (root: HTMLElement, code: number) => root.querySelector(`[data-code="${code}"]`)?.textContent
    const show = (state: Partial<KeyboardState>) => act(() => { window.__dsKeyboard!.update({ ...base, ...state }) })

    it('the hint bar says L2 is Shift with the ⇧ icon, and the dictionary has no 「大写」 for it', () => {
      const { container } = render(<FloatingKeyboard />)
      const hint = [...container.querySelectorAll('.floating-keyboard-hints > span')].find(span => span.querySelector('[data-key="l2"]'))
      expect(hint?.textContent).toBe('Shift')
      expect(hint?.querySelector('[data-key="shift"] svg')).not.toBeNull()   // the ⇧ key icon
      expect(Object.keys(dictionary)).not.toContain('keyboard.floating.hint.shift.label')
      expect(Object.values(dictionary)).not.toContain('大写')
    })

    it('L2 held: the caps show the US shifted characters, and back when let go', () => {
      const { container } = render(<FloatingKeyboard />)
      show({})
      expect([cap(container, 0), cap(container, 19), cap(container, 20), cap(container, 41), cap(container, 43), cap(container, 47)]).toEqual(['a', '2', '3', ';', ',', '.'])
      show({ shift: true })
      expect([cap(container, 0), cap(container, 19), cap(container, 20), cap(container, 41), cap(container, 43), cap(container, 47)]).toEqual(['A', '@', '#', ':', '<', '>'])
      expect(container.querySelector('[data-code="56"]')?.classList.contains('is-lit')).toBe(true)
      show({})
      expect(cap(container, 19)).toBe('2')
      expect(container.querySelector('.is-lit')).toBeNull()
    })

    it('with 中 on: the Pinyin full-width punctuation, plain and shifted', () => {
      const { container } = render(<FloatingKeyboard />)
      show({ chinese: true })
      expect([43, 47, 41, 42, 50, 33, 30].map(code => cap(container, code))).toEqual(['，', '。', '；', '、', '·', '【', '】'])
      expect(cap(container, 0)).toBe('a')
      show({ chinese: true, shift: true })
      expect([43, 47, 18, 21, 22, 25, 29, 27, 44, 41, 39, 33, 30, 50].map(code => cap(container, code)))
        .toEqual(['《', '》', '！', '¥', '……', '（', '）', '——', '？', '：', '“', '「', '」', '～'])
      expect(cap(container, 19)).toBe('@')   // not in the Pinyin table: the US one
      expect(cap(container, langCode)).toBe('中')
    })

    it('a ⇧ cap latched shows the shifted caps and lights, until the latch comes off', () => {
      const { container } = render(<FloatingKeyboard />)
      show({ latched: [56] })
      expect(cap(container, 19)).toBe('@')
      expect(container.querySelector('[data-code="56"]')?.classList.contains('is-lit')).toBe(true)
      expect(container.querySelector('[data-code="56"]')?.getAttribute('aria-pressed')).toBe('true')
      show({ latched: [] })
      expect(cap(container, 19)).toBe('2')
    })
  })

  describe('KBD-SHIFT: the emoji page', () => {
    const base: KeyboardState = { open: true, shift: false, latched: [], chinese: false, swapConfirm: false }
    const show = (state: Partial<KeyboardState>) => act(() => { window.__dsKeyboard!.update({ ...base, ...state }) })

    it('the letters page has the 😊 cap beside 中/英, and the hint names Options', () => {
      const { container } = render(<FloatingKeyboard />)
      show({})
      const bottom = [...container.querySelectorAll('.mac-keyboard-main .mac-keyboard-keys')].at(-1)!
      const codes = [...bottom.querySelectorAll('button[data-code]')].map(cap => Number(cap.getAttribute('data-code')))
      expect(codes.slice(0, 2)).toEqual([langCode, emojiCapCode])
      expect(container.querySelector(`[data-code="${emojiCapCode}"]`)?.textContent).toBe(emojiCapLabel)
      const hint = [...container.querySelectorAll('.floating-keyboard-hints > span')].find(span => span.querySelector(`[data-key="${pageKey}"]`))
      expect(hint?.textContent).toBe(dictionary['keyboard.floating.hint.emoji.label'])
    })

    it('shows the recent row and one category; L1 / R1 turn it round, the focus keeping its place', () => {
      const { container } = render(<FloatingKeyboard />)
      layout(container)
      show({ emoji: true, recent: ['🍕', '😀'] })
      layout(container)
      expect(container.getAttribute('data-page') ?? container.querySelector('.floating-keyboard')?.getAttribute('data-page')).toBe('emoji')
      expect(container.querySelector('[role="tablist"]')).not.toBeNull()
      expect(container.querySelector(`[data-code="${recentBase}"]`)?.textContent).toBe('🍕')
      let step = window.__dsKeyboard!.home()
      expect(step).toMatchObject({ code: sectionBase, text: emojiSections[0].emoji[0] })
      act(() => { step = window.__dsKeyboard!.move('right') })
      expect(step).toMatchObject({ code: sectionBase + 1, text: emojiSections[0].emoji[1] })
      act(() => { step = window.__dsKeyboard!.section(1) })
      expect(step).toMatchObject({ code: sectionBase + 1, text: emojiSections[1].emoji[1] })
      expect(container.querySelector('[role="tab"][aria-selected="true"]')?.textContent).toBe(dictionary[`keyboard.floating.emoji.${emojiSections[1].id}.name` as keyof typeof dictionary])
      act(() => { step = window.__dsKeyboard!.section(-2) })
      expect(step.text).toBe(emojiSections.at(-1)!.emoji[1])   // round past the first
      const hints = [...container.querySelectorAll('.floating-keyboard-hints > span')].map(span => span.textContent)
      expect(hints).toContain(dictionary['keyboard.floating.hint.letters.label']); expect(hints).toContain(dictionary['keyboard.floating.hint.back.label'])
    })

    it('finds an emoji: in the recent row, or its category turned up; none for a letter', () => {
      const { container } = render(<FloatingKeyboard />)
      show({ emoji: true, recent: ['🍕'] })
      expect(window.__dsKeyboard!.find('🍕')).toMatchObject({ code: recentBase, text: '🍕' })
      let step: ReturnType<KeyboardApi['find']> = null
      act(() => { step = window.__dsKeyboard!.find('🐶') })
      const nature = emojiSections.findIndex(s => s.id === 'nature')
      expect(step).toMatchObject({ code: sectionBase + emojiSections[nature].emoji.indexOf('🐶'), text: '🐶' })
      expect(container.querySelector('.is-focus')?.textContent).toBe('🐶')
      expect(window.__dsKeyboard!.find('a')).toBeNull()
    })

    it('back on the letters, the focus is where it left them (the 😊 cap)', () => {
      render(<FloatingKeyboard />)
      show({})
      window.__dsKeyboard!.focus(emojiCapCode)
      show({ emoji: true })
      expect(window.__dsKeyboard!.home().code).toBe(sectionBase)
      show({ emoji: false })
      expect(window.__dsKeyboard!.home().code).toBe(emojiCapCode)
      expect(window.__dsKeyboard!.home().code).toBe(homeCode)
    })
  })

  describe('KBD-SHIFT 补', () => {
    const base: KeyboardState = { open: true, shift: false, latched: [], chinese: false, swapConfirm: false }
    const hintOf = (root: HTMLElement, key: string) => [...root.querySelectorAll('.floating-keyboard-hints > span')].find(span => span.querySelector(`[data-key="${key}"]`))
    it('the page switch draws Create — the button that works (PadKeyboard.pageButton) — on both pages', () => {
      expect(pageKey).toBe('create')
      const { container } = render(<FloatingKeyboard />)
      act(() => { window.__dsKeyboard!.update(base) })
      expect(hintOf(container, 'create')?.textContent).toBe(dictionary['keyboard.floating.hint.emoji.label'])
      expect(hintOf(container, 'options')?.textContent).toBe(dictionary['keyboard.floating.hint.lang.label'])   // KBD-MORE: Options is 中/英
      act(() => { window.__dsKeyboard!.update({ ...base, emoji: true }) })
      expect(hintOf(container, 'create')?.textContent).toBe(dictionary['keyboard.floating.hint.letters.label'])
    })
    it('the right stick moves it: its icon and 「挪位」, on both pages', () => {
      const { container } = render(<FloatingKeyboard />)
      act(() => { window.__dsKeyboard!.update(base) })
      expect(hintOf(container, 'rs')?.textContent).toBe(dictionary['keyboard.floating.hint.move.label'])
      // KBD-MORE: the right stick is the preset set's right-stick picture (as the key overview draws it), not a drawn shape.
      expect(hintOf(container, 'rs')?.querySelector('.padicon')?.getAttribute('style')).toContain('playstation_button_r3_outline')
      act(() => { window.__dsKeyboard!.update({ ...base, emoji: true }) })
      expect(hintOf(container, 'rs')?.textContent).toBe(dictionary['keyboard.floating.hint.move.label'])
    })
  })

  describe('KBD-MORE', () => {
    const base: KeyboardState = { open: true, shift: false, latched: [], chinese: true, swapConfirm: false }
    const words = (root: HTMLElement) => [...root.querySelectorAll('.floating-keyboard-hints > span')].map(span => span.textContent)
    const keyOf = (root: HTMLElement, word: string) => [...root.querySelectorAll('.floating-keyboard-hints > span')]
      .find(span => span.textContent === dictionary[`keyboard.floating.hint.${word}.label` as keyof typeof dictionary])?.querySelector('[data-key]')?.getAttribute('data-key')
    it('△ deletes and □ is space; Create (left) comes before Options (right), as they sit on the controller', () => {
      expect(langKey).toBe('options')
      const { container } = render(<FloatingKeyboard />)
      act(() => { window.__dsKeyboard!.update(base) })
      expect(keyOf(container, 'delete')).toBe('triangle'); expect(keyOf(container, 'space')).toBe('square')
      const all = words(container)
      expect(all.indexOf(dictionary['keyboard.floating.hint.emoji.label'])).toBeLessThan(all.indexOf(dictionary['keyboard.floating.hint.lang.label']))
      act(() => { window.__dsKeyboard!.update({ ...base, emoji: true }) })
      expect(keyOf(container, 'delete')).toBe('triangle'); expect(keyOf(container, 'space')).toBe('square')
    })
    it('with L2 held the right stick says 「大小」 (it sizes the keyboard), else 「挪位」', () => {
      const { container } = render(<FloatingKeyboard />)
      act(() => { window.__dsKeyboard!.update(base) })
      expect(keyOf(container, 'move')).toBe('rs'); expect(keyOf(container, 'size')).toBeUndefined()
      act(() => { window.__dsKeyboard!.update({ ...base, shift: true }) })
      expect(keyOf(container, 'size')).toBe('rs'); expect(keyOf(container, 'move')).toBeUndefined()
    })
    describe('KBD-GLIDE: a finger slides the focus from where it is', () => {
      const open = () => {
        const { container } = render(<FloatingKeyboard />)
        act(() => { window.__dsKeyboard!.update(base) })
        layout(container)
        act(() => { window.__dsKeyboard!.focus(homeCode) })
        return (x: number, y: number, fresh = false) => { let step; act(() => { step = window.__dsKeyboard!.slide(x, y, fresh) }); return (step as unknown as KeyboardStep).code }
      }
      it('one key across is the next cap; it holds on near the edge, both ways', () => {
        const slide = open()
        expect(slide(0.7, 0, true)).toBe(homeCode)   // past G's edge, not clearly
        expect(slide(0.2, 0)).toBe(4)   // H
        expect(slide(-0.4, 0)).toBe(4)   // back over the edge: still H
        expect(slide(-0.4, 0)).toBe(homeCode)
      })
      it('a new slide starts from the middle of the cap, and so does one after the d-pad moved the focus', () => {
        const slide = open()
        slide(0.7, 0, true)
        expect(slide(0.7, 0, true)).toBe(homeCode)
        act(() => { window.__dsKeyboard!.move('right') })
        expect(slide(0.7, 0)).toBe(4)
      })
      it('along a row, a little up or down does not change the row', () => {
        const slide = open()
        slide(0, 0.7, true)
        expect(slide(1, 0)).toBe(4)
      })
      it('at the side it stays, and turns back at once', () => {
        const slide = open()
        expect(slide(-30, 0, true)).toBe(57)   // caps lock, the row's left end
        expect(slide(2.5, 0)).not.toBe(57)
      })
    })
  })
})
