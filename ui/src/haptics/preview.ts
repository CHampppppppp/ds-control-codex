// CFG-HAPTIC: the 「音圈」 page's native side for the browser preview (and, its catalog, the component tests). Nothing
// plays; a render draws the envelope's amplitude so the picture behind the curves looks like the App's.
import type { Catalog, CueRequest, Rendered } from '../contracts/haptics'
import { MATERIALS } from './grains'
import { ampAt } from './model'
import { t } from '../i18n'

const range = (a: number, b: number): [number, number] => [a, b]
export const previewCatalog = (): Catalog => ({
  cues: [
    { name: 'tick', kind: 'grains', label: t('haptics.template.tap.name'), seconds: 0.05, copy: { layers: [{ grains: [{ freq: 200, duration: 0.05, attack: 0.001, decay: 0.01, amp: 0.5, pan: 0 }] }] } },
    { name: 'summon', kind: 'grains', label: null, seconds: 0.4, copy: { layers: [{ seed: 7, grains: [{ freq: 90, duration: 0.4, attack: 0.01, decay: 0.1, amp: 0.8, pan: 0 }] }] } },
  ],
  events: [
    { name: 'desktop-on', cue: 'summon', alwaysOn: true },
    { name: 'web-select', cue: 'tick', alwaysOn: false },
    { name: 'reminder-water', cue: 'tick', alwaysOn: false },
  ],
  materials: { ...MATERIALS },
  clipPresets: [{ name: 'Rumble', duration: 0.8, gain: 1, attack: 0.05, release: 0.2, releaseCurve: 1, panStart: 0, panEnd: 0,
    source: { kind: 'tone', wave: 'sine', freqStart: 60, freqEnd: 40, amRate: 0, amDepth: 0 } }],
  voicing: { lowHz: 55, highHz: 150, attackMS: 3, releaseMS: 8 },
  limits: { cueSeconds: 3, amp: range(0, 1.5), gain: range(0, 2), clipGain: range(0, 3), eventGain: range(0, 2), freq: range(20, 1000),
    grainDuration: range(0.001, 3), decay: range(0.001, 3), attack: range(0, 1), unit: range(0, 1), partial: range(1, 8), pan: range(-1, 1),
    pitch: range(0.25, 4), q: range(0.1, 20), amRate: range(0, 100), clipDuration: range(0.01, 3), clipEnvelope: range(0, 3),
    releaseCurve: range(0.1, 10), pulseRate: range(0, 100), voicingHz: range(20, 400), attackMS: range(0, 100), releaseMS: range(0, 500),
    maxCues: 64, maxLayers: 16, maxGrains: 64, maxHits: 64, maxMaterials: 16, namePattern: '^[a-z0-9][a-z0-9-]{0,39}$', labelLength: 40,
    envelopePoints: 16, envelopeValue: range(0, 1.5), envelopeHz: range(20, 1000), bend: range(0.1, 10), harmonics: 8 },
  feel: 'rubber', strength: 1,
})

/** A cue's length as the App would say (an envelope's last point; enough for the preview and the tests). */
export const previewSeconds = (request: CueRequest) => Math.max(0.05, ...(request.cue?.layers ?? []).map(layer =>
  (layer.at ?? 0) + (layer.envelope ? layer.envelope.amp[layer.envelope.amp.length - 1].t : layer.clip?.duration ?? 0.05)))

/** Peaks per 10 ms: the envelope's amplitude split by its pan, or a flat block for anything else. */
export function previewRender(request: CueRequest): Rendered {
  const length = previewSeconds(request), cells = Math.ceil(length * 100)
  const layer = request.cue?.layers.length === 1 ? request.cue.layers[0] : undefined
  const e = layer?.envelope
  if (!e) return { seconds: length, left: Array(cells).fill(0.5), right: Array(cells).fill(0.25) }
  const pan = e.pan ?? 0, peak = (i: number) => Math.min(1, ampAt(e, (i + 0.5) / 100))
  return { seconds: length, left: Array.from({ length: cells }, (_, i) => peak(i) * Math.min(1, 1 - pan)),
    right: Array.from({ length: cells }, (_, i) => peak(i) * Math.min(1, 1 + pan)) }
}

/** The haptic commands of the browser preview; `undefined` for anything else. */
export function previewHaptics(type: string, payload: Record<string, unknown>): unknown {
  switch (type) {
    case 'hapticCatalog': return previewCatalog()
    case 'hapticRender': return previewRender(payload as CueRequest)
    case 'hapticPreview': return { ...previewRender(payload as CueRequest), played: false }
    case 'hapticEvent': return { played: false }
    default: return undefined
  }
}
