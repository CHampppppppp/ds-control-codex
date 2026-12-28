// CFG-HAPTIC: the 「音圈」 page's bridge commands (AppBridge+Haptics.swift) and the configuration shapes of
// `haptics.cues` / `haptics.materials` / `haptics.events` (HapticCueLibrary.swift reads them strictly).
import type { Clip, Grain, Voicing } from '../haptics/protocol'

export type HitKind = 'tap' | 'thump' | 'impact'
/** Only an impact has a material, and it needs one: the App refuses anything else. */
export type Hit = { amp: number; pan: number; pitch?: number; delay?: number } & ({ kind: 'impact'; material: string } | { kind: Exclude<HitKind, 'impact'>; material?: undefined })
export interface Pulse { atMS: number; durationMS: number; strong: number; weak: number }
/** The workbench's layer (HapticEnvelope.swift): `bend` shapes the segment that ends at the point (1 straight). */
export interface AmpPoint { t: number; v: number; bend?: number }
export interface FreqPoint { t: number; hz: number }
export interface Envelope { amp: AmpPoint[]; freq: FreqPoint[]; harmonics?: number[]; noise?: number; pan?: number }

/** One layer: exactly one of grains / hits / clip / pulses / asset / envelope. */
export interface CueLayer {
  at?: number
  grains?: Grain[]
  hits?: Hit[]
  clip?: Clip
  pulses?: Pulse[]
  /** `assets/haptics/….wav` or `.ahap`. */
  asset?: string
  envelope?: Envelope
  /** Only for an asset layer, 0–2. */
  gain?: number
  followPan?: boolean
  muted?: boolean
  seed?: number
}
export interface CueDefinition { label?: string; layers: CueLayer[] }
export interface Material { freq: number; freqEnd: number; decay: number; noise: number; partial?: number; duration: number }
export interface EventSetting { cue?: string; enabled?: boolean; gain?: number }
export type LayerKind = 'grains' | 'hits' | 'clip' | 'pulses' | 'asset' | 'envelope'

export interface CatalogCue { name: string; kind: 'preset' | 'grains'; label: string | null; seconds: number; copy: CueDefinition | null }
export interface CatalogEvent { name: string; cue: string; alwaysOn: boolean }
export interface Limits {
  cueSeconds: number; amp: [number, number]; gain: [number, number]; clipGain: [number, number]; eventGain: [number, number]
  freq: [number, number]; grainDuration: [number, number]; decay: [number, number]; attack: [number, number]; unit: [number, number]
  partial: [number, number]; pan: [number, number]; pitch: [number, number]; q: [number, number]; amRate: [number, number]
  clipDuration: [number, number]; clipEnvelope: [number, number]; releaseCurve: [number, number]; pulseRate: [number, number]
  voicingHz: [number, number]; attackMS: [number, number]; releaseMS: [number, number]
  maxCues: number; maxLayers: number; maxGrains: number; maxHits: number; maxMaterials: number; namePattern: string; labelLength: number
  envelopePoints: number; envelopeValue: [number, number]; envelopeHz: [number, number]; bend: [number, number]; harmonics: number
}
export interface Catalog {
  cues: CatalogCue[]
  events: CatalogEvent[]
  materials: Record<string, Material>
  clipPresets: Clip[]
  voicing: Omit<Voicing, 'gain'>
  limits: Limits
  feel: string
  strength: number
}
/** Per 10 ms the peak (0–1) of each coil. */
export interface Rendered { seconds: number; left: number[]; right: number[] }

/** What to render: a cue in effect by name, or a definition (saved or not), with the page's unsaved library. */
export interface CueRequest {
  name?: string
  cue?: CueDefinition
  materials?: Record<string, Material>
  voicing?: Partial<Omit<Voicing, 'gain'>>
  cues?: Record<string, CueDefinition>
  gain?: number
  feel?: string
}

/** The editor's own actions' voice-coil cues (HapticEditorCue in HapticCues.swift), sent with `hapticEvent`. */
export const hapticEvents = ['bind', 'nudge', 'layer', 'copy', 'import', 'export', 'too-long'] as const
export type HapticEvent = typeof hapticEvents[number]

export interface HapticCommands {
  hapticCatalog: { payload: Record<string, never>; result: Catalog }
  hapticRender: { payload: CueRequest; result: Rendered }
  hapticPreview: { payload: CueRequest; result: Rendered & { played: boolean } }
  hapticStop: { payload: Record<string, never>; result: Record<string, never> }
  hapticImport: { payload: Record<string, never>; result: { path: string | null; seconds?: number } }
  hapticExport: { payload: Omit<CueRequest, 'gain' | 'feel'> & { fileName: string }; result: { path: string | null } }
  hapticEvent: { payload: { name: `haptic-${HapticEvent}` }; result: { played: boolean } }
}
