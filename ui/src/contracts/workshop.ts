// CFG-REMIND · Workshop: the voice editor's bridge commands (AppBridge+Workshop.swift). Audio stays in the App; the page
// gets a summary of each source and sends back an edit list.
import type { RecordingStopReason } from './snapshot'

/** A piece of a source, in seconds. */
export interface Segment { source: string; start: number; end: number }
/** One imported file or recording: per 10 ms the peak (0–127) and RMS (dBFS × 10, at least −1000). */
export interface Source { id: string; name: string; seconds: number; peak: number[]; rms: number[] }
export interface SavedVoice { path: string; seconds: number; warning?: string | null }
export interface OpenedVoice { name: string; sources: Source[]; segments: Segment[] }
/** A voice in `assets/voice/`; `project`: saved here, opens again as its pieces. */
export interface VoiceEntry { path: string; name: string; seconds: number; project: boolean }

/** Seconds of summary per cell. */
export const cellSeconds = 0.01
/** What a voice bound to a reminder may last; the App refuses longer. */
export const voiceLimit = 20

/** Every Workshop action's voice-coil cue (WorkshopNames.swift), sent with `workshopEvent`. */
export const workshopEvents = ['select', 'split', 'cut', 'splice', 'remove', 'undo', 'record-start', 'record-stop', 'saved',
  'save-failed', 'too-long', 'tool', 'open', 'play', 'stop'] as const
export type WorkshopEvent = typeof workshopEvents[number]

/** Where a voice is tried: the controller's speaker, the computer's own output, or one of its outputs (`Workshop.Output`). */
export type VoiceOutput = 'controller' | 'computer' | `device:${string}`
/** An output the computer has now, by the name its system shows. */
export interface OutputDevice { id: string; name: string }

export interface WorkshopCommands {
  workshopImport: { payload: { source: 'panel' | 'drop' }; result: { sources: Source[] } }
  /** REC-LEVEL: `level` answers the live strip's new 10 ms peak cells (0–127) from cell `from`, the seconds of sound so far (0 until the microphone is open), and `stopped` when it ended on its own. */
  workshopRecord: { payload: { action: 'start' | 'stop' } | { action: 'level'; from: number }; result: { recording?: boolean; source?: Source | null; peaks?: number[]; seconds?: number; stopped?: RecordingStopReason } }
  /** `output` in the answer is where it plays: the computer's own output when the asked one is not there. */
  workshopPlay: { payload: { segments: Segment[]; from?: number; to?: number; output?: VoiceOutput }; result: { seconds: number; output: VoiceOutput | 'none' } }
  workshopOutputs: { payload: Record<string, never>; result: { outputs: OutputDevice[] } }
  workshopStop: { payload: Record<string, never>; result: Record<string, never> }
  workshopSave: { payload: { name: string; segments: Segment[] }; result: SavedVoice }
  workshopOpen: { payload: { path: string | null }; result: OpenedVoice }
  workshopList: { payload: Record<string, never>; result: { voices: VoiceEntry[]; limit: number } }
  workshopEvent: { payload: { name: `workshop-${WorkshopEvent}` }; result: { played: boolean } }
}
