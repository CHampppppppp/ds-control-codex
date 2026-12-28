// MP-01 (12-10, 320 × 360): in the memo panel the text ran on under the tags on the sheet's lower edge — the writing box
// ended mid-line, so the last line it showed was cut in half against the tag row. The box is now whole lines high and
// stops above the foot: the lowest line it can show ends at or above the tag row's upper edge.
import { render } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { MarkdownEditor, wholeLines } from './MarkdownEditor'

describe('the plain sheet\'s writing box (MP-01)', () => {
  afterEach(() => vi.restoreAllMocks())

  it('is a whole number of lines high, never past the room above the foot', () => {
    // 15 px at 1.6 = 24 px lines, 12 px above the text, nothing below.
    for (const room of [60, 83, 100, 121, 239, 250, 285]) {
      const height = wholeLines(room, 24, 12, 0)
      expect((height - 12) % 24).toBe(0)
      expect(height <= room || height === 36).toBe(true)   // one line at least, even when less room is left
      expect(room - height).toBeLessThan(24)
    }
  })

  it.each([['440 × 560', 285], ['320 × 360', 121]])('at %s the last line ends above the tag row', (_, sheet) => {
    const foot = 38
    vi.spyOn(HTMLElement.prototype, 'clientHeight', 'get').mockImplementation(function (this: HTMLElement) { return this.classList.contains('memo-editor-paper') ? sheet : 0 })
    vi.spyOn(HTMLElement.prototype, 'offsetHeight', 'get').mockImplementation(function (this: HTMLElement) { return this.classList.contains('memo-editor-foot') ? foot : 0 })
    const real = window.getComputedStyle
    vi.spyOn(window, 'getComputedStyle').mockImplementation((element, pseudo) => {
      const style = real(element, pseudo)
      if (!(element instanceof HTMLTextAreaElement)) return style
      return { ...style, lineHeight: '24px', paddingTop: '12px', paddingBottom: '0px' } as CSSStyleDeclaration
    })
    const view = render(<MarkdownEditor plain label="正文" value={'一行\n'.repeat(40)} onChange={() => undefined} addFiles={() => Promise.resolve(null)}
      foot={<span>标签</span>} />)
    const box = view.container.querySelector('textarea')!
    const height = parseFloat(box.style.height)
    const tagsTop = sheet - foot                  // the foot stands on the sheet's lower edge
    const lastLineBottom = 12 + Math.floor((height - 12) / 24) * 24
    expect(lastLineBottom).toBeLessThanOrEqual(tagsTop)
    expect(height).toBe(lastLineBottom)          // the box ends where its last whole line does: nothing shows cut
  })
})
