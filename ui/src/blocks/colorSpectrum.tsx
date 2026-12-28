// ST-04 · 小色谱（STAGE design.md §3.2, approved-picker.png）: the whole small colour picker, open at once inside a layer
// (工坊 › 主题's five rows and every place on the sample). From the top: the colour's name and 「还原此色」, the plane
// (saturation across, brightness up, at the hue), the hue strip, the value box, the candidate colours. No step before it:
// no swatch row first and no 「更多」 (handoff §1, acceptance T7).
//
// It is controlled: `value` is the colour being tried, every move calls `onChange` (the sample wears it at once). What the
// layer does when it closes (keep it, or put back what it was) is its owner's (themeCanvas.tsx).
//
// The controller: ✕ on the plane picks it up (`data-pad-hold`); then ← → saturation, ↑ ↓ brightness, L2 / R2 (keyboard
// PageDown / PageUp) the hue, the right stick saturation and brightness, △ the next candidate; ✕ keeps it and closes the
// layer (`onDone`), ○ puts back what it was and closes it (the Esc goes up to the layer). Every step has a voice-coil cue:
// `detent` a step, `edge` the hue round, `wall` at the end of a range, `select` a candidate. A custom editor:
// ui/src/rules/rules.ts.
import { useLayoutEffect, useRef, useState, type KeyboardEvent, type PointerEvent } from 'react'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { rgb } from '../theme/color'
import { colorReading, fromHsv, toHsv, type Hsv } from './colorPicker'
import { SwatchField, TextField, type Swatch } from './fields'
import './colorSpectrum.css'

/** What one press moves by. */
export const spectrumSteps = { saturation: 5, value: 5, hue: 5, stickSaturation: 0.15, stickValue: 0.15, cueSaturation: 10, cueValue: 10 } as const

/** `#abc`, `abc`, `#aabbcc` or `aabbcc` → `#aabbcc`; anything else null. */
export function readHex(text: string): string | null {
  const bare = text.trim().replace(/^#/, '').toLowerCase()
  if (/^[0-9a-f]{6}$/.test(bare)) return `#${bare}`
  if (/^[0-9a-f]{3}$/.test(bare)) return `#${[...bare].map(c => c + c).join('')}`
  return null
}

/** The plane at a hue: saturation across, brightness up. A pixel at a time (no gradients, docs/ui-rules.md §长相). */
function paintPlane(canvas: HTMLCanvasElement | null, h: number) {
  const context = canvas?.getContext?.('2d')
  if (!canvas || !context) return
  const { width, height } = canvas, image = context.createImageData(width, height)
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const [r, g, b] = rgb(fromHsv({ h, s: x / (width - 1) * 100, v: 100 - y / (height - 1) * 100 })), at = (y * width + x) * 4
    image.data[at] = r; image.data[at + 1] = g; image.data[at + 2] = b; image.data[at + 3] = 255
  }
  context.putImageData(image, 0, 0)
}
/** The hue strip, once. */
function paintHue(canvas: HTMLCanvasElement | null) {
  const context = canvas?.getContext?.('2d')
  if (!canvas || !context) return
  const { width, height } = canvas, image = context.createImageData(width, height)
  for (let x = 0; x < width; x++) {
    const [r, g, b] = rgb(fromHsv({ h: x / width * 360, s: 100, v: 100 }))
    for (let y = 0; y < height; y++) { const at = (y * width + x) * 4; image.data[at] = r; image.data[at + 1] = g; image.data[at + 2] = b; image.data[at + 3] = 255 }
  }
  context.putImageData(image, 0, 0)
}

export function ColorSpectrum({ label, value, start, colors, active = true, onChange, onPick, onDone, note, compact }: {
  /** The colour's name (底色 …): the head, and the plane's name for assistive technology. */
  label: string
  /** The colour being tried now. */
  value: string
  /** What it was when the layer opened: 「还原此色」 goes back to it. */
  start: string
  /** The candidate colours, each named. */
  colors: readonly Swatch[]
  /** Open (painted, and the controller's keys taken); a closed layer keeps its size but paints nothing. */
  active?: boolean
  /** Every move: the colour as it is now. */
  onChange: (color: string) => void
  /** A candidate clicked: that colour, kept at once (the layer closes). */
  onPick: (color: string) => void
  /** ✕ on the plane while it is picked up: keep what is tried and close. */
  onDone: () => void
  /** Why the colour will not show as picked, and what it shows as instead (the contrast guard); null when it will. */
  note?: string | null
  /** Two columns, about 190px high (the plane and the hue on the left, the value box, the candidates and the reading on
   *  the right): where there is not the room for the full one above or below what it colours. Short windows always. */
  compact?: boolean
}) {
  const cue = usePadCue()
  const plane = useRef<HTMLCanvasElement>(null), hueStrip = useRef<HTMLCanvasElement>(null)
  // The hue and saturation are kept here, so a grey (no hue) or black (no saturation) does not lose them.
  const [hsv, setHsv] = useState<Hsv>(() => toHsv(value))
  const shown = fromHsv(hsv) === value.toLowerCase() ? hsv : toHsv(value)
  const latest = useRef({ hsv: shown, onChange }); latest.current = { hsv: shown, onChange }
  const set = (next: Hsv) => { latest.current.hsv = next; setHsv(next); const color = fromHsv(next); if (color !== value.toLowerCase()) latest.current.onChange(color) }
  useLayoutEffect(() => { if (active) paintPlane(plane.current, shown.h) }, [active, shown.h])
  useLayoutEffect(() => { if (active) paintHue(hueStrip.current) }, [active])
  const [hexError, setHexError] = useState(false)

  /** One step with its cue. */
  const step = (change: Partial<Hsv>) => {
    const before = latest.current.hsv
    const h = before.h + (change.h ?? 0), s = Math.min(100, Math.max(0, before.s + (change.s ?? 0))), v = Math.min(100, Math.max(0, before.v + (change.v ?? 0)))
    const stuck = (change.s !== undefined && s === before.s) || (change.v !== undefined && v === before.v)
    if (!stuck) set({ h: (h + 360) % 360, s, v })
    cue(stuck ? 'wall' : h >= 360 || h < 0 ? 'edge' : 'detent')
  }
  const nextCandidate = () => {
    if (!colors.length) { cue('wall'); return }
    const now = fromHsv(latest.current.hsv), at = colors.findIndex(color => color.value.toLowerCase() === now)
    set(toHsv(colors[(at + 1) % colors.length].value)); cue('select')
  }
  const keys: Record<string, () => void> = {
    ArrowLeft: () => step({ s: -spectrumSteps.saturation }), ArrowRight: () => step({ s: spectrumSteps.saturation }),
    ArrowUp: () => step({ v: spectrumSteps.value }), ArrowDown: () => step({ v: -spectrumSteps.value }),
    PageDown: () => step({ h: -spectrumSteps.hue }), PageUp: () => step({ h: spectrumSteps.hue }),
    '+': nextCandidate,
  }
  // Picked up by the controller (or Enter on the keyboard, through the engine): the keys are the plane's.
  const [held, setHeldState] = useState(false)
  const heldNow = useRef(false)
  const setHeld = (next: boolean) => { heldNow.current = next; setHeldState(next) }
  const planeKey = (event: KeyboardEvent<HTMLButtonElement>) => {
    if (event.key === 'Enter' && heldNow.current) { event.preventDefault(); onDone(); return }   // the layer closing says it (drawer-out)
    const run = heldNow.current ? keys[event.key] : undefined
    if (run) { event.preventDefault(); run() }
  }
  // The right stick while it is picked up: saturation across, brightness up; a cue every so many percent.
  const travelled = useRef({ s: 0, v: 0 })
  useLayoutEffect(() => {
    const element = plane.current?.parentElement
    if (!element) return
    const hold = (event: Event) => setHeld((event as CustomEvent<boolean>).detail)
    const drag = (event: Event) => {
      const { dx, dy } = (event as CustomEvent<{ dx: number; dy: number }>).detail
      event.preventDefault()
      const ds = dx * spectrumSteps.stickSaturation, dv = -dy * spectrumSteps.stickValue, before = latest.current.hsv
      set({ h: before.h, s: Math.min(100, Math.max(0, before.s + ds)), v: Math.min(100, Math.max(0, before.v + dv)) })
      const run = travelled.current
      run.s += ds; run.v += dv
      if (Math.abs(run.s) >= spectrumSteps.cueSaturation || Math.abs(run.v) >= spectrumSteps.cueValue) { run.s = 0; run.v = 0; cue('detent') }
    }
    element.addEventListener('padhold', hold); element.addEventListener('padscroll', drag)
    return () => { element.removeEventListener('padhold', hold); element.removeEventListener('padscroll', drag) }
  })   // eslint-disable-line react-hooks/exhaustive-deps -- re-bound each render, reads `latest`

  const pick = (event: PointerEvent<HTMLElement>, change: (x: number, y: number) => Partial<Hsv>) => {
    if (!(event.buttons & 1) && event.type !== 'pointerdown') return
    const box = event.currentTarget.getBoundingClientRect()
    if (!box.width || !box.height) return
    if (event.type === 'pointerdown') event.currentTarget.setPointerCapture?.(event.pointerId)
    const x = Math.min(1, Math.max(0, (event.clientX - box.left) / box.width)), y = Math.min(1, Math.max(0, (event.clientY - box.top) / box.height))
    set({ ...latest.current.hsv, ...change(x, y) })
  }
  const onPlane = (event: PointerEvent<HTMLElement>) => pick(event, (x, y) => ({ s: Math.round(x * 100), v: Math.round((1 - y) * 100) }))
  const onHue = (event: PointerEvent<HTMLElement>) => pick(event, x => ({ h: Math.min(359, Math.round(x * 360)) }))
  const hold = [`lr:${t('color.pad.saturation.label')}`, `ud:${t('color.pad.value.label')}`, `triggers:${t('color.pad.hue.label')}`,
    `primary:${t('color.pad.swatch.label')}`, `back:${t('pad.hint.discard.action')}`].join(',')
  const now = fromHsv(shown)

  return <span className="b-spectrum" role="group" aria-label={label} data-compact={compact || undefined}>
    <span className="b-spectrum-head">
      <b>{label}</b>
      <button type="button" className="b-spectrum-restore" disabled={now === start.toLowerCase()} onClick={() => { set(toHsv(start)); cue('detent') }}>
        {t('color.spectrum.restore.action')}
      </button>
    </span>
    <button type="button" className="b-spectrum-plane" data-pad-hold={hold} data-pad-triggers="value" aria-label={label}
      aria-description={colorReading(now)} data-held={held || undefined}
      onKeyDown={planeKey} onPointerDown={onPlane} onPointerMove={onPlane}>
      <canvas ref={plane} width={160} height={96} aria-hidden="true" />
      <i className="b-spectrum-mark" aria-hidden="true" style={{ left: `${shown.s}%`, top: `${100 - shown.v}%`, background: now }} />
    </button>
    <span className="b-spectrum-hue" aria-hidden="true" onMouseDown={event => event.preventDefault()} onPointerMove={onHue}
      onPointerDown={event => { (event.currentTarget.previousElementSibling as HTMLElement).focus({ preventScroll: true }); onHue(event) }}>
      <canvas ref={hueStrip} width={180} height={1} />
      <i className="b-spectrum-mark" style={{ left: `${shown.h / 360 * 100}%`, top: '50%', background: fromHsv({ h: shown.h, s: 100, v: 100 }) }} />
    </span>
    <span className="b-spectrum-foot">
      <TextField label={t('color.spectrum.hex.label')} value={now.toUpperCase()} maxLength={7} spellCheck={false} autoComplete="off" width={96}
        onCommit={text => { const color = readHex(text); setHexError(color === null); if (color) { set(toHsv(color)); cue('detent') } }} />
      <SwatchField label={t('color.spectrum.swatches.label')} colors={colors} value={now} picker={false} onCommit={onPick} />
    </span>
    {hexError && <small className="b-spectrum-note" role="status">{t('color.spectrum.hex.error')}</small>}
    {note !== undefined && <small className="b-spectrum-note" data-guard="" data-none={!note || undefined} role="status">{note}</small>}
    <output className="b-spectrum-reading" aria-live="polite">{t('color.spectrum.reading.status', { h: Math.round(shown.h) % 360, s: Math.round(shown.s), v: Math.round(shown.v) })}</output>
  </span>
}

