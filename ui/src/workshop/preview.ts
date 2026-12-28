// Browser preview only: simulated native audio I/O. No files, microphone or speakers are accessed.
import type { OpenedVoice, Segment, Source, VoiceEntry } from '../contracts/workshop'
import { t } from '../i18n'

const projects = new Map<string, OpenedVoice>()
let imported = 0, recordStart = 0
const length = (segments: Segment[]) => segments.reduce((sum, piece) => sum + piece.end - piece.start, 0)
const sources = new Map<string, Source>()
function sample(seconds: number): Source {
  const id = `preview-${++imported}`
  const source = { id, name: t('workshop.preview.sample.name'), seconds,
    peak: Array.from({ length: seconds * 100 }, (_, i) => i % 240 < 160 ? Math.round(35 + 65 * Math.abs(Math.sin(i * 0.17))) : 0),
    rms: Array.from({ length: seconds * 100 }, (_, i) => i % 240 < 160 ? -180 : -1000) }
  sources.set(id, source); return source
}
export function previewWorkshop(type: string, payload: Record<string, unknown>): unknown {
  const segments = (payload.segments ?? []) as Segment[]
  switch (type) {
    case 'workshopImport': return { sources: [sample(40)] }
    case 'workshopRecord': {
      // REC-LEVEL: a voice-like rise and fall for the live strip; `?stop=1` in the preview's address ends it on its own after 3 s.
      if (payload.action === 'start') { recordStart = Date.now(); return { recording: true } }
      if (payload.action === 'level') {
        const seconds = (Date.now() - recordStart) / 1000, from = Number(payload.from ?? 0), to = Math.floor(seconds * 100)
        const peaks = Array.from({ length: Math.max(0, to - from) }, (_, i) => Math.round(20 + 90 * Math.abs(Math.sin((from + i) * 0.05)) * ((from + i) % 180 < 120 ? 1 : 0.1)))
        return { peaks, seconds, ...(new URLSearchParams(location.search).get('stop') && seconds > 3 ? { stopped: 'deviceLost' } : {}) }
      }
      return { source: sample(3) }
    }
    case 'workshopPlay': return { seconds: Number(payload.to ?? length(segments)) - Number(payload.from ?? 0), output: String(payload.output ?? 'computer').startsWith('device:') ? payload.output : 'computer' }
    case 'workshopOutputs': return { outputs: [{ id: 'speakers', name: 'Speakers (Realtek(R) Audio)' }, { id: 'headset', name: 'WH-1000XM5' }] }
    case 'workshopSave': {
      const path = `assets/voice/${payload.name}.wav`
      projects.set(path, { name: String(payload.name), segments, sources: [...new Set(segments.map(piece => piece.source))].map(id => sources.get(id)!) })
      return { path, seconds: length(segments) }
    }
    case 'workshopList': return { limit: 20, voices: [...projects].map(([path, project]): VoiceEntry => ({ path, name: project.name, seconds: length(project.segments), project: true })) }
    case 'workshopOpen': return projects.get(String(payload.path)) ?? { name: '', sources: [], segments: [] }
    case 'workshopEvent': return { played: false }
    default: return {}
  }
}
