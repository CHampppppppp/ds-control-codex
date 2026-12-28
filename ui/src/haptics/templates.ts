// CFG-HAPTIC 工作台: where a new cue starts. The material ones are the lab's material table (`grains.ts`, from the
// 音圈实验室 `ds-control-voicecoil` @ 9f0ab4e, upstream Jellybit/DualSense-Haptic-Designer, MIT) turned into curves:
// the attack, the exponential decay as a bent fall (bend ≈ length ÷ decay), the pitch glide, the noise, and the second
// partial as the nearest harmonic. The long ones are drawn after the lab's clip presets of the same name (Heartbeat,
// Laser charge, Explosion, Engine rumble) and its tap / thump grains; their numbers are new.
import type { Envelope } from '../contracts/haptics'
import { MATERIALS, type MaterialName } from './grains'
import { t } from '../i18n'

export interface Template { id: string; label: string; envelope: Envelope }

export const materialLabels: Record<MaterialName, string> = { wood: t('haptics.material.wood.name'), glass: t('haptics.material.glass.name'), metal: t('haptics.material.metal.name'), rubber: t('haptics.material.rubber.name'), stone: t('haptics.material.stone.name'), soft: t('haptics.material.soft.name') }
function fromMaterial(name: MaterialName): Template {
  const m = MATERIALS[name]
  const harmonics = m.partial ? Array.from({ length: Math.min(8, Math.round(m.partial)) }, (_, i) => i === 0 ? 1 : i === Math.round(m.partial!) - 1 ? 0.4 : 0) : undefined
  return { id: name, label: materialLabels[name], envelope: {
    amp: [{ t: 0, v: 0 }, { t: 0.002, v: 1 }, { t: m.duration, v: 0, bend: Math.min(10, Math.round((m.duration / m.decay) * 10) / 10) }],
    freq: [{ t: 0, hz: m.freq }, { t: m.duration, hz: m.freqEnd }],
    ...(harmonics ? { harmonics } : {}), ...(m.noise ? { noise: m.noise } : {}),
  } }
}

export const templates: Template[] = [
  { id: 'tap', label: t('haptics.template.tap.name'), envelope: { amp: [{ t: 0, v: 0 }, { t: 0.001, v: 0.8 }, { t: 0.03, v: 0, bend: 4.3 }], freq: [{ t: 0, hz: 230 }, { t: 0.03, hz: 184 }], noise: 0.15 } },
  { id: 'thump', label: t('haptics.template.thud.name'), envelope: { amp: [{ t: 0, v: 0 }, { t: 0.003, v: 1 }, { t: 0.12, v: 0, bend: 3.4 }], freq: [{ t: 0, hz: 110 }, { t: 0.12, hz: 50 }] } },
  ...(['wood', 'metal', 'glass', 'rubber', 'stone', 'soft'] as MaterialName[]).map(fromMaterial),
  { id: 'heartbeat', label: t('haptics.template.heartbeat.name'), envelope: {
    amp: [{ t: 0, v: 0 }, { t: 0.006, v: 1 }, { t: 0.1, v: 0, bend: 3 }, { t: 0.2, v: 0 }, { t: 0.206, v: 0.7 }, { t: 0.32, v: 0, bend: 3 }],
    freq: [{ t: 0, hz: 70 }, { t: 0.32, hz: 50 }] } },
  { id: 'hum', label: t('haptics.template.hum.name'), envelope: {
    amp: [{ t: 0, v: 0 }, { t: 0.05, v: 0.6 }, { t: 0.5, v: 0.6 }, { t: 0.7, v: 0, bend: 2 }], freq: [{ t: 0, hz: 150 }], harmonics: [1, 0.3] } },
  { id: 'charge', label: t('haptics.template.charge.name'), envelope: {
    amp: [{ t: 0, v: 0 }, { t: 1.2, v: 0.9, bend: 0.5 }, { t: 1.3, v: 0, bend: 2 }], freq: [{ t: 0, hz: 80 }, { t: 1.2, hz: 400 }], harmonics: [1, 0.2] } },
  { id: 'explosion', label: t('haptics.template.blast.name'), envelope: {
    amp: [{ t: 0, v: 0 }, { t: 0.01, v: 1.2 }, { t: 1.2, v: 0, bend: 4 }], freq: [{ t: 0, hz: 70 }, { t: 1.2, hz: 35 }], harmonics: [1, 0.5], noise: 0.6 } },
  { id: 'engine', label: t('haptics.template.engine.name'), envelope: {
    amp: [{ t: 0, v: 0 }, { t: 0.2, v: 0.5 }, { t: 1.2, v: 0.5 }, { t: 1.5, v: 0 }], freq: [{ t: 0, hz: 45 }, { t: 1.5, hz: 55 }], harmonics: [1, 0.6, 0.3], noise: 0.3 } },
]
export const template = (id: string) => templates.find(t => t.id === id) ?? templates[0]
