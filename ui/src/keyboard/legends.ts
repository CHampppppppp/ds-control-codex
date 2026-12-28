// KBD-SHIFT: what a cap of the floating keyboard shows — lower-case letters and the plain characters, or, with shift held
// (L2) or latched (the ⇧ cap), what shift makes of the key; with 中 on, the Pinyin full-width punctuation. The tables
// are data (`legends.json`). Display only: the key goes out as its code and the input method decides the character.
import tables from './legends.json'

type Table = Record<string, string>
const usShift: Table = tables.us.shift, pinyinPlain: Table = tables.pinyin.plain, pinyinShift: Table = tables.pinyin.shift

/** The legend of the cap `code` whose own label (the Mac keyboard's, upper-case letters) is `base`. */
export function legend(code: number, base: string, { shift, chinese }: { shift: boolean; chinese: boolean }): string {
  const key = String(code)
  if (/^[A-Z]$/.test(base)) return shift ? base : base.toLowerCase()
  if (chinese) {
    const own = (shift ? pinyinShift : pinyinPlain)[key]
    if (own) return own
  }
  return (shift ? usShift[key] : undefined) ?? base
}
