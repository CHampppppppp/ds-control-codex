// The page that draws the Agent's marks (`PageGroup`, Sources/PAL/PageWindow.swift), each part (parts.ts) where the system wants
// it. macOS gives every part a window of its own; Windows, where a window of the browser is dear, one window over each screen
// with the parts as sheets in it. All of them are opened by this page and so run in its
// process. Kept light on purpose: no React and no dictionary; the words come from the app.
import { say } from '../core/panelChannel'
import { applyTheme } from '../theme/apply'
import { currentTheme, subscribeTheme } from '../theme/current'
import { receiveNativeTheme } from '../theme/native'
import { wearIslands } from './look'
import { Part, type Kind } from './parts'
import { Sheets, type Place } from './sheets'
import { widest } from './softEdge'
import './pick.css'

declare global {
  interface Window {
    /** A window for each part. */
    __dsOpen?: (names: string[]) => void
    /** A window over each screen, this page's own over the first; the parts lie in them, the lowest first.
     *  `glow`: the widest a glow gets, in the screen's own pixels. */
    __dsOver?: (names: string[], screens: number, glow: number) => void
    /** Over the screens: where each part lies now, on each screen it reaches, in that screen's points. */
    __dsPut?: (places: Record<string, Place[]>) => void
    /** From a window's own page, once it is there (window.ts). */
    __dsPart?: (name: string, window: Window) => void
    __dsPick?: {
      /** Draws the parts named (null: empties them); answers the sizes of those whose words decide it. */
      update(parts: Record<string, unknown>, accents: string[]): Record<string, [number, number]>
      /** Says `{ type: 'drawn', serial }` once the windows of the parts named have shown what was last drawn in them. */
      drawn(serial: number, names: string[]): void
    }
  }
}
const windows = new Map<string, Window>(), parts = new Map<string, Part>()
let accents: string[] = [], sheets: Sheets | undefined

/** The theme, and the islands' colours, which give way to the accents. */
function wear() {
  const theme = currentTheme()
  for (const { document } of windows.values()) {
    applyTheme(theme, document.documentElement)
    wearIslands(document.documentElement, theme, accents)
  }
}
const open = (name: string) => window.open(`pick-part.html#${name}`, name, 'popup')
const root = (of: Window) => of.document.getElementById('root')!

window.__dsOpen = names => names.forEach(open)
window.__dsOver = (names, screens, glow) => {
  widest.pixels = glow
  sheets = new Sheets(names)
  window.__dsPart!('0', window)
  for (let screen = 1; screen < screens; screen++) open(String(screen))
}
window.__dsPut = places => sheets?.put(places)
window.__dsPart = (name, opened) => {
  windows.set(name, opened)
  if (sheets) sheets.over(Number(name), root(opened))
  else parts.set(name, new Part(name.split('-')[0] as Kind, root(opened)))
  wear()
  say({ type: 'part', name })
}
window.__dsPick = {
  update(next, colors) {
    if (colors.join() !== accents.join()) { accents = colors; wear() }
    const sizes: Record<string, [number, number]> = {}
    for (const [name, content] of Object.entries(next)) {
      const size = sheets ? sheets.show(name, content) : parts.get(name)?.show(content as never)
      if (size) sizes[name] = size
    }
    return sizes
  },
  drawn(serial, names) {
    const on = names.map(name => (sheets ? sheets.screens(name).map(String) : [name]).flatMap(at => windows.get(at) ?? []))
    // A part that is in no window is not to be seen: it is never said.
    if (on.some(at => !at.length)) return
    // The first frame draws it; by the next one it has been handed to the screen.
    const frame = (window: Window) => new Promise<void>(done => { window.requestAnimationFrame(() => window.requestAnimationFrame(() => done())) })
    void Promise.all([...new Set(on.flat())].map(frame)).then(() => say({ type: 'drawn', serial }))
  },
}
receiveNativeTheme()
subscribeTheme(wear)
say({ type: 'ready' })
