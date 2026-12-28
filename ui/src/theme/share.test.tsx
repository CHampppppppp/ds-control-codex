// TASTE-603: 主题分享. Export then import gives back all eight values and the name; bad or out-of-range text is refused
// with what is wrong; the format carries a version; the page and Swift (dsctl) read and write the same text.
import { describe, expect, it } from 'vitest'
import { t } from '../i18n'
import { decodeTheme, encodeTheme, presets, shapes, textures, type Theme } from '.'

/** The same texts are in Tests/DSConfigTests/ThemeConfigTests.swift (testShareTextIsThePages). */
export const shared: [string, string, Theme][] = [
  ['dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/晴空', '晴空', presets[0].theme],
  ['dstheme:1/para/-6.5/holo/0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c/雾 / 夜', '雾 / 夜', { shape: 'para', angle: -6.5, tex: 'holo', colors: { paper: '#0a0f14', ink: '#d5e6ee', slab: '#6fd3f0', acid: '#ffb23e', alert: '#ff5a3c' } }],
]
export const bad: [string, string][] = [
  ['{"shape":"para"}', 'theme.share.prefix.error'],
  ['dstheme:2/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x', 'theme.share.version.error'],
  ['dstheme:1/para/12/flat', 'theme.share.parts.error'],
  ['dstheme:1/round/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x', 'theme.share.shape.error'],
  ['dstheme:1/para/25/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x', 'theme.share.angle.error'],
  ['dstheme:1/para/abc/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x', 'theme.share.angle.error'],
  ['dstheme:1/para/12/shiny/ffffff-0b1026-0062f2-d4ff2a-ff4b26/x', 'theme.share.tex.error'],
  ['dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a/x', 'theme.share.colors.error'],
  ['dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b2g/x', 'theme.share.colors.error'],
  ['dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/', 'theme.share.name.error'],
  ['dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/' + '长'.repeat(25), 'theme.share.name.error'],
]

describe('主题分享 (TASTE-603)', () => {
  it('writes and reads the shared texts', () => {
    for (const [text, name, theme] of shared) {
      expect(encodeTheme(name, theme)).toBe(text)
      expect(decodeTheme(text)).toEqual({ ok: true, name, theme })
    }
  })

  // REFIT: the trapezoids are gone; a text shared while they existed still reads.
  it('reads a text shared when there were trapezoids, as a parallelogram', () => {
    expect(decodeTheme('dstheme:1/trap/6/holo/0a0f14-d5e6ee-6fd3f0-ffb23e-ff5a3c/雾岸')).toMatchObject({ ok: true, name: '雾岸', theme: { shape: 'para', angle: 6 } })
  })

  it('export then import: all eight values and the name, for every preset and many made-up themes', () => {
    const themes: Theme[] = presets.map(preset => preset.theme)
    // A fixed sequence, so a failure shows again on the next run. `|| 0`: an angle that rounds to -0 is written "0" and
    // read back as 0, which toEqual tells apart from -0 (this failed about one run in forty).
    let seed = 603
    const random = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648
    for (let i = 0; i < 200; i++) {
      const hex = () => '#' + Math.floor(random() * 0x1000000).toString(16).padStart(6, '0')
      themes.push({ shape: 'para', tex: textures[(i >> 2) % 3], angle: Math.round((random() * 40 - 20) * 100) / 100 || 0,
        colors: { paper: hex(), ink: hex(), slab: hex(), acid: hex(), alert: hex() } })
    }
    for (const theme of themes) expect(decodeTheme(encodeTheme('名字', theme))).toEqual({ ok: true, name: '名字', theme })
  })

  it.each(bad)('refuses %s and says what is wrong', (text, error) => {
    const decoded = decodeTheme(text)
    expect(decoded).toMatchObject({ ok: false, error })
    if (!decoded.ok) expect(t(decoded.error, decoded.values)).not.toMatch(/\{\w+\}/)
  })
})
