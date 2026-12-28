// CFG-HAPTIC: the native side of the 「音圈」 page for component tests — a small catalog, renders that report a length,
// imports, and config writes kept like the App keeps them. The real bridge, model, Workshop and settings run unchanged.
import { BridgeClient } from '../bridge'
import type { Config } from '../contracts'
import type { CueDefinition, CueRequest, EventSetting } from '../contracts/haptics'
import { fixture } from '../test/setup'
import { settingValue } from '../settings/SettingRows'
import { previewCatalog, previewSeconds as seconds } from './preview'
import { t } from '../i18n'

export const catalog = previewCatalog

export function hapticFixture() {
  const original = fixture(); original.client.dispose()
  const { envelope, snapshot } = original
  snapshot.haptics = { feel: 'rubber', strength: 1, feels: ['rubber', 'wood', 'motor'] }
  envelope.catalog.settings = [{ path: 'haptics.enabled', label: t('workshop.tool.haptic.name'), kind: 'boolean', min: null, max: null },
    { path: 'haptics.voicing.lowHz', label: t('haptics.sample.low.name'), kind: 'number', min: 20, max: 400 }]
  Object.assign(envelope.defaults, { haptics: { enabled: true } })
  const messages: Array<{ id: string; type: string; payload: Record<string, unknown> }> = []
  const failures = new Set<string>()
  const state = { imported: { path: 'assets/haptics/boom.wav', seconds: 1.2 } as { path: string | null; seconds?: number }, exported: 'Desktop/cue.wav' as string | null }
  const client = new BridgeClient(raw => {
    const message = raw as typeof messages[number]; messages.push(message)
    queueMicrotask(() => {
      if (failures.has(message.type)) { client.receive({ version: 1, id: message.id, ok: false, error: { code: 'INVALID_CONFIG', message: t('settings.rejected.error'), fields: [] } }); return }
      const request = message.payload as CueRequest
      let result: unknown = {}
      switch (message.type) {
        case 'getConfig': result = structuredClone(envelope); break
        case 'getSnapshot': result = structuredClone(snapshot); break
        case 'validateConfig': result = { valid: true, fields: [] }; break
        case 'applyConfig':
          envelope.config = structuredClone(message.payload.config as Config)
          envelope.revision = { ...envelope.revision, counter: envelope.revision.counter + 1 }
          result = structuredClone(envelope); break
        case 'hapticCatalog': result = catalog(); break
        case 'hapticRender': case 'hapticPreview': {
          const length = seconds(request), cells = Math.ceil(length * 100)
          result = { seconds: length, left: Array(cells).fill(0.5), right: Array(cells).fill(0.25), ...(message.type === 'hapticPreview' ? { played: true } : {}) }; break
        }
        case 'hapticImport': result = state.imported; break
        case 'hapticExport': result = { path: state.exported }; break
        case 'workshopList': result = { voices: [], limit: 20 }; break
        case 'workshopEvent': case 'hapticEvent': result = { played: true }; break
      }
      client.receive({ version: 1, id: message.id, ok: true, result })
    })
  })
  /** Every voice-coil cue the page asked for, in order (`workshop-…` and `haptic-…`). */
  const cues = () => messages.filter(m => m.type === 'workshopEvent' || m.type === 'hapticEvent').map(m => String(m.payload.name))
  const config = {
    cues: () => (settingValue(envelope.config, 'haptics.cues') ?? {}) as Record<string, CueDefinition>,
    events: () => (settingValue(envelope.config, 'haptics.events') ?? {}) as Record<string, EventSetting>,
    materials: () => settingValue(envelope.config, 'haptics.materials') as Record<string, unknown> | undefined,
  }
  return { client, messages, failures, envelope, snapshot, state, cues, config }
}
