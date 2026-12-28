// TASTE-213 · 手柄取色器。`ColorField` is a button with the colour and its value; ✕ picks it up (`data-pad-hold`) and the
// picker opens under it: the right stick (or ← → ↑ ↓) moves over hue and saturation, L2 / R2 (keyboard [ ]) make it
// darker or brighter, △ (keyboard T) jumps to the next colour of the palette; ✕ keeps it, ○ puts back what it was.
// Every step has a voice-coil cue. The mouse picks on the plane and the strip. A custom editor: ui/src/rules/rules.ts.
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type PointerEvent, type ReactNode } from 'react'
import { hex, rgb } from '../theme/color'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'

export interface Hsv { h: number; s: number; v: number }

/** `#rrggbb` → hue 0–360, saturation and value 0–100, unrounded so every colour comes back the same. */
export function toHsv(color: string): Hsv {
  const [r, g, b] = rgb(color).map(part => part / 255)
  const max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min
  let h = 0
  if (d) h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4
  return { h: ((h * 60) + 360) % 360, s: max ? d / max * 100 : 0, v: max * 100 }
}
/** Hue 0–360, saturation and value 0–100 → `#rrggbb`, lower case. */
export function fromHsv({ h, s, v }: Hsv): string {
  const c = v / 100 * s / 100, x = c * (1 - Math.abs((h / 60) % 2 - 1)), m = v / 100 - c
  const [r, g, b] = h < 60 ? [c, x, 0] : h < 120 ? [x, c, 0] : h < 180 ? [0, c, x] : h < 240 ? [0, x, c] : h < 300 ? [x, 0, c] : [c, 0, x]
  return hex([r, g, b].map(part => Math.round((part + m) * 255))).toLowerCase()
}

/** What ← → ↑ ↓ and L2 / R2 move by, and how far the right stick has to go for one cue. */
/** About how tall the open panel is (plane, value bar, swatches, reading). */
const panelHeight = 240

export const pickerSteps = { hue: 5, saturation: 5, value: 5, stickHue: 0.25, stickSaturation: 0.15, cueHue: 15, cueSaturation: 10 } as const

/** How the colour reads: its value and the three numbers. */
export const colorReading = (color: string) => {
  const { h, s, v } = toHsv(color)
  return t('color.pad.reading.status', { hex: color.toUpperCase(), h: Math.round(h) % 360, s: Math.round(s), v: Math.round(v) })
}

/** The plane: hue across, saturation up, at this value. Drawn a pixel at a time (no gradients, docs/ui-rules.md §长相). */
function paint(canvas: HTMLCanvasElement | null, v: number) {
  const context = canvas?.getContext('2d')
  if (!canvas || !context) return
  const { width, height } = canvas, image = context.createImageData(width, height)
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const [r, g, b] = rgb(fromHsv({ h: x / width * 360, s: 100 - y / (height - 1) * 100, v })), at = (y * width + x) * 4
    image.data[at] = r; image.data[at + 1] = g; image.data[at + 2] = b; image.data[at + 3] = 255
  }
  context.putImageData(image, 0, 0)
}

export function PadColorPicker({ label, value, onCommit, disabled, className, palette, children, style, onDraft }: { label: string; value: string; onCommit: (color: string) => void
  disabled?: boolean; className?: string
  /** FIX-1207 · a place on a picture (the theme sample) instead of the chip and its value: what the button shows. */
  children?: ReactNode
  /** Where it stands (a place on a picture). */
  style?: CSSProperties
  /** While it is picked up, the colour as it is now (so what it paints follows at once); null when it is put down. */
  onDraft?: (color: string | null) => void
  /** The colours △ steps through (the app's palette). */
  palette: readonly string[] }) {
  const cue = usePadCue()
  const button = useRef<HTMLButtonElement>(null), plane = useRef<HTMLCanvasElement>(null)
  const [open, setOpen] = useState<{ start: string; at: { left: number; top: number } } | null>(null)
  /** R3-09: the panel is at least 320px wide (design.md §3.13 E); kept inside the window. */
  const inside = (left: number) => Math.max(16, Math.min(left, window.innerWidth - 320 - 16))
  /** …and its top inside the window too (a large place on a picture reaches the bottom bar). */
  const below = (top: number) => Math.max(16, Math.min(top, window.innerHeight - panelHeight - 64))
  const [draft, setDraft] = useState<Hsv>(() => toHsv(value))
  const latest = useRef({ draft, value, open, onCommit }); latest.current = { draft, value, open, onCommit }
  const ending = useRef<'keep' | 'restore'>('keep'), started = useRef<string | null>(null)
  /** The draft, also kept in `latest` at once so held keys and the stick go on from the last step. */
  const set = (next: Hsv) => { latest.current.draft = next; setDraft(next) }
  const shown = open ? fromHsv(draft) : value

  /** Open (picked up, or clicked): starts from the stored colour. Already open: stays as it is. */
  const begin = () => {
    if (started.current !== null) return
    const box = button.current?.getBoundingClientRect(), start = latest.current.value
    started.current = start; ending.current = 'keep'
    set(toHsv(start))
    setOpen({ start, at: { left: inside(box?.left ?? 0), top: below((box?.bottom ?? 0) + 8) } })
  }
  /** Closed (put down, or left): keeps the colour, or puts back the one it started from (○ / Esc). */
  const finish = () => {
    const start = started.current
    if (start === null) return
    started.current = null; setOpen(null)
    if (ending.current === 'restore') { set(toHsv(start)); return }
    const next = fromHsv(latest.current.draft)
    if (next !== start) latest.current.onCommit(next)
  }
  const ends = useRef({ begin, finish }); ends.current = { begin, finish }
  /** Picked up by the controller (it puts it down); else opened by a click, and Enter / Esc put it down here. */
  const byPad = useRef(false)

  // Picked up / put down by the controller engine (`padhold`); the mouse opens it with a click and closes it by leaving.
  useEffect(() => {
    const element = button.current
    if (!element) return
    const held = (event: Event) => { byPad.current = (event as CustomEvent<boolean>).detail; if (byPad.current) ends.current.begin(); else ends.current.finish() }
    element.addEventListener('padhold', held)
    return () => element.removeEventListener('padhold', held)
  }, [])
  useLayoutEffect(() => { if (open) paint(plane.current, draft.v) }, [open, draft.v])
  // The panel is fixed to the window, but a transformed page (`.pad-page` keeps its slide's transform) makes itself the
  // box it is fixed to: measure where it landed and move it by the difference (FIX-1207: it opened ~110px low).
  const panel = useRef<HTMLSpanElement>(null)
  const at = open?.at
  useLayoutEffect(() => {
    const element = panel.current
    if (!element || !at) return
    element.style.translate = ''
    const box = element.getBoundingClientRect(), dx = at.left - box.left, dy = at.top - box.top
    if (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5) element.style.translate = `${dx}px ${dy}px`
  }, [at?.left, at?.top])   // eslint-disable-line react-hooks/exhaustive-deps -- `at` is read through its numbers
  const drafting = useRef(onDraft); drafting.current = onDraft
  const now = open ? fromHsv(draft) : null
  useEffect(() => { drafting.current?.(now) }, [now])
  // The panel is fixed under the button: it follows when the page scrolls or the window changes size.
  const opened = !!open
  useEffect(() => {
    if (!opened) return
    const follow = () => {
      const box = button.current?.getBoundingClientRect()
      if (box) setOpen(now => now && { ...now, at: { left: inside(box.left), top: below(box.bottom + 8) } })
    }
    window.addEventListener('scroll', follow, true); window.addEventListener('resize', follow)
    return () => { window.removeEventListener('scroll', follow, true); window.removeEventListener('resize', follow) }
  }, [opened])

  /** One step, with its cue: `detent` when it moved, `edge` when the hue went round, `wall` at the end of a range. */
  const step = (change: Partial<Record<keyof Hsv, number>>) => {
    const before = latest.current.draft
    const h = before.h + (change.h ?? 0), s = Math.min(100, Math.max(0, before.s + (change.s ?? 0))), v = Math.min(100, Math.max(0, before.v + (change.v ?? 0)))
    const stuck = (change.s !== undefined && s === before.s) || (change.v !== undefined && v === before.v)
    if (!stuck) set({ h: (h + 360) % 360, s, v })
    cue(stuck ? 'wall' : h >= 360 || h < 0 ? 'edge' : 'detent')
  }
  const keys: Record<string, () => void> = {
    ArrowLeft: () => step({ h: -pickerSteps.hue }), ArrowRight: () => step({ h: pickerSteps.hue }),
    ArrowUp: () => step({ s: pickerSteps.saturation }), ArrowDown: () => step({ s: -pickerSteps.saturation }),
    PageUp: () => step({ v: pickerSteps.value }), PageDown: () => step({ v: -pickerSteps.value }),
    '+': () => {
      const now = fromHsv(latest.current.draft), at = palette.findIndex(color => color.toLowerCase() === now)
      set(toHsv(palette[(at + 1) % palette.length])); cue('select')
    },
  }
  // The right stick while it is picked up: hue across, saturation up; a cue every so many degrees / percent.
  const travelled = useRef({ h: 0, s: 0 })
  useEffect(() => {
    const element = button.current
    if (!element || !open) return
    const drag = (event: Event) => {
      const { dx, dy } = (event as CustomEvent<{ dx: number; dy: number }>).detail
      event.preventDefault()
      const dh = dx * pickerSteps.stickHue, ds = -dy * pickerSteps.stickSaturation
      const before = latest.current.draft
      set({ h: (before.h + dh + 360) % 360, s: Math.min(100, Math.max(0, before.s + ds)), v: before.v })
      const run = travelled.current
      run.h += dh; run.s += ds
      if (Math.abs(run.h) >= pickerSteps.cueHue || Math.abs(run.s) >= pickerSteps.cueSaturation) { run.h = 0; run.s = 0; cue('detent') }
    }
    element.addEventListener('padscroll', drag)
    return () => element.removeEventListener('padscroll', drag)
  }, [open, cue])

  const pick = (event: PointerEvent<HTMLElement>, change: (x: number, y: number) => Partial<Hsv>) => {
    if (!(event.buttons & 1) && event.type !== 'pointerdown') return
    const box = event.currentTarget.getBoundingClientRect()
    if (!box.width || !box.height) return
    const x = Math.min(1, Math.max(0, (event.clientX - box.left) / box.width)), y = Math.min(1, Math.max(0, (event.clientY - box.top) / box.height))
    set({ ...latest.current.draft, ...change(x, y) })
  }
  // What the hint bar says while it is picked up (the engine reads it only then; before, it says ✕ 拿起 like any held editor).
  const hold = [`lr:${t('color.pad.hue.label')}`, `ud:${t('color.pad.saturation.label')}`, `triggers:${t('color.pad.value.label')}`,
    `primary:${t('color.pad.swatch.label')}`, `back:${t('pad.hint.discard.action')}`].join(',')

  return <span className={`b-colorpad ${className ?? ''}`} style={style}>
    <button ref={button} type="button" className="b-color" data-field="color" data-pad-hold={hold} data-pad-triggers="value" aria-label={label}
      aria-expanded={!!open} aria-description={colorReading(shown)} disabled={disabled} style={{ ['--b-color' as string]: shown }}
      onClick={() => { if (!latest.current.open) begin() }}
      onBlur={event => { if (!event.currentTarget.parentElement?.contains(event.relatedTarget as Node | null)) finish() }}
      onKeyDown={event => {
        if (!latest.current.open) return
        // ✕ / Enter and ○ / Esc are not taken: the engine puts the picker down (`padhold` false) and that closes it.
        if (event.key === 'Enter' || event.key === 'Escape') {
          ending.current = event.key === 'Enter' ? 'keep' : 'restore'
          if (!byPad.current) { event.preventDefault(); event.stopPropagation(); finish() }
          return
        }
        const run = keys[event.key]
        if (run) { event.preventDefault(); run() }
      }}>
      {children ?? <><i className="b-color-chip" aria-hidden="true" /><span className="b-color-value">{shown.toUpperCase()}</span></>}
    </button>
    {open && <span ref={panel} className="b-colorpad-panel" role="group" aria-label={label} style={{ left: open.at.left, top: open.at.top }}
      onPointerDown={event => event.preventDefault()}>
      <span className="b-colorpad-area">
      <canvas ref={plane} className="b-colorpad-plane" width={240} height={120} aria-hidden="true"
        onPointerDown={event => pick(event, (x, y) => ({ h: Math.round(x * 359), s: Math.round((1 - y) * 100) }))}
        onPointerMove={event => pick(event, (x, y) => ({ h: Math.round(x * 359), s: Math.round((1 - y) * 100) }))} />
      <i className="b-colorpad-mark" aria-hidden="true" style={{ left: `${draft.h / 360 * 100}%`, top: `${100 - draft.s}%` }} />
      </span>
      <span className="b-colorpad-value" aria-hidden="true" style={{ ['--v' as string]: draft.v / 100 }}
        onPointerDown={event => pick(event, x => ({ v: Math.round(x * 100) }))} onPointerMove={event => pick(event, x => ({ v: Math.round(x * 100) }))} />
      <span className="b-colorpad-swatches" aria-hidden="true">{palette.map(color => <i key={color} style={{ background: color }}
        onPointerDown={() => set(toHsv(color))} />)}</span>
      <output className="b-colorpad-reading" aria-live="polite">{colorReading(fromHsv(draft))}</output>
    </span>}
  </span>
}
