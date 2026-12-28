// KEY-ICONS: the bar's key icons are the App's preset set; a changed icon file fails here until the copy follows.
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
await import('../content_scripts/ds_pick_overlay.js')

const preset = name => readFileSync(new URL(`../../ui/public/input-icons/playstation/playstation_button_color_${name}.svg`, import.meta.url), 'utf8')

describe('pad icons', () => {
  it.each(['cross', 'circle', 'square', 'triangle'])('%s is the preset icon', name => {
    expect(preset(name)).toContain(` d="${globalThis.DsPadIcons[name]}"`)
  })
})
