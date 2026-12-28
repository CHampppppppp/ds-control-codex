import { describe, expect, it } from 'vitest'
import {
  keyLabelForKeyCode,
  macosKeyCodeFor,
  supportedKeyboardEventCodes
} from './macosKeyCodes'

describe('macOS virtual key codes', () => {
  it('uses the physical Carbon layout instead of alphabetical offsets', () => {
    expect(macosKeyCodeFor('KeyA')).toBe(0)
    expect(macosKeyCodeFor('KeyB')).toBe(11)
    expect(macosKeyCodeFor('KeyQ')).toBe(12)
    expect(macosKeyCodeFor('KeyZ')).toBe(6)
  })

  it('maps navigation and function keys', () => {
    expect(macosKeyCodeFor('Enter')).toBe(36)
    expect(macosKeyCodeFor('Escape')).toBe(53)
    expect(macosKeyCodeFor('F1')).toBe(122)
    expect(macosKeyCodeFor('ArrowRight')).toBe(124)
  })

  it('rejects unsupported browser-only codes', () => {
    expect(macosKeyCodeFor('BrowserBack')).toBeUndefined()
  })
})

const label = (code: string) => keyLabelForKeyCode(macosKeyCodeFor(code)!)

describe('physical key labels', () => {
  it('labels a key by its physical identity, not the layout character', () => {
    expect(label('Digit1')).toBe('1')
    expect(label('Digit2')).toBe('2')
    expect(label('Semicolon')).toBe(';')
  })

  /** A one-space label is invisible and reads as "nothing recorded" downstream. */
  it('names keys whose character would be blank or ambiguous', () => {
    expect(label('Space')).toBe('Space')
    expect(label('Tab')).toBe('⇥')
    expect(label('Enter')).toBe('↩')
    expect(label('Escape')).toBe('Esc')
  })

  it('has no label for a key it cannot post', () => {
    expect(macosKeyCodeFor('Numpad1')).toBeUndefined()
    expect(macosKeyCodeFor('IntlBackslash')).toBeUndefined()
  })

  /**
   * The recorder needs both halves for every key it accepts, and every label has
   * to survive the autosave validator's `trim()` emptiness test.
   */
  it('pairs every supported code with a non-blank label', () => {
    expect(supportedKeyboardEventCodes.length).toBeGreaterThan(0)
    for (const code of supportedKeyboardEventCodes) {
      expect(macosKeyCodeFor(code), code).toEqual(expect.any(Number))
      expect(label(code).trim(), code).toBeTruthy()
    }
  })
})

describe('keyLabelForKeyCode', () => {
  it('shows standard and keypad names, with a readable fallback for unknown codes', async () => {
    const { keyLabelForKeyCode } = await import('./macosKeyCodes')
    expect(keyLabelForKeyCode(0)).toBe('A')
    expect(keyLabelForKeyCode(123)).toBe('←')
    expect(keyLabelForKeyCode(82)).toBe('小键盘 0')
    expect(keyLabelForKeyCode(55)).toBe('左 Command')
    expect(keyLabelForKeyCode(52)).toBe('其他键（键码 52）')
  })
})
