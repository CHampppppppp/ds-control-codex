// 移植自音圈实验室 `ds-control-voicecoil` @ 9f0ab4e 的 `lab-ui/src/haptics/grains.ts`，它又移植自上游
// DualSense Haptic Designer（Jellybit/DualSense-Haptic-Designer，提交 e4653e82，MIT，见 THIRD_PARTY_NOTICES.md）
// 的 src/renderer/src/haptics/dsp.ts。只取颗粒构造与材质表：渲染在 Swift（VoiceCoil/Synth）里做。
// 这里用来给新加的层一个起点，并估算一层有多长（3 秒上限在页面上先标红；原生侧再校验）。
import type { Grain } from './protocol'

export type MaterialName = 'wood' | 'glass' | 'metal' | 'rubber' | 'stone' | 'soft'

export const MATERIALS: Record<MaterialName, { freq: number; freqEnd: number; decay: number; noise: number; partial?: number; duration: number }> = {
  wood: { freq: 190, freqEnd: 150, decay: 0.018, noise: 0.35, duration: 0.07 },
  glass: { freq: 340, freqEnd: 330, decay: 0.04, noise: 0.15, partial: 2.4, duration: 0.14 },
  metal: { freq: 260, freqEnd: 255, decay: 0.09, noise: 0.1, partial: 2.76, duration: 0.3 },
  rubber: { freq: 85, freqEnd: 60, decay: 0.03, noise: 0.05, duration: 0.09 },
  stone: { freq: 150, freqEnd: 110, decay: 0.012, noise: 0.5, duration: 0.05 },
  soft: { freq: 60, freqEnd: 45, decay: 0.05, noise: 0.0, duration: 0.12 },
}

/** Short crisp tap — footsteps of a tiny critter. */
export function tapGrain(amp: number, pan: number, freq = 230): Grain {
  return { freq, freqEnd: freq * 0.8, duration: 0.03, attack: 0.001, decay: 0.007, amp, pan, noise: 0.15 }
}

/** Low thump with pitch drop — landing, heartbeat. */
export function thumpGrain(amp: number, pan: number, freq = 110): Grain {
  return { freq, freqEnd: freq * 0.45, duration: 0.12, attack: 0.003, decay: 0.035, amp, pan }
}
