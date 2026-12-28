// TASTE-521 · 空状态全查 (design.md §3.6: an empty state is a 时刻). Every page and every list says what to do next when
// it is empty, with the one moment block: `<Moment inline>` for an empty page, `<Moment compact>` for an empty list in a
// card. A bare hint or notice for an `….empty…` key is not an empty state. PENDING only shrinks (empty since the keymap
// and combo pages came in with TASTE-501/502).
import { describe, expect, it } from 'vitest'
import { named, pageFiles, read, withoutComments } from './scan'

const PENDING: string[] = []
const bare = /<(Hint|Notice)\b[^>]*>\s*\{\s*t\(\s*'[^']*\.empty[.']/

describe('空状态 (TASTE-521)', () => {
  it('an empty page or list is a moment, not a bare hint', () => {
    const found = pageFiles().filter(path => !PENDING.includes(named(path)) && bare.test(withoutComments(read(path))))
    expect(found.map(named), '空的时候用时刻：整页 <Moment inline>，卡片里的列表 <Moment compact>').toEqual([])
  })
  it('the pending list names files that still need it', () => {
    const left = pageFiles().filter(path => PENDING.includes(named(path)))
    expect(left.filter(path => !bare.test(withoutComments(read(path)))).map(named), '已经改好，从 PENDING 里拿掉').toEqual([])
  })
})
