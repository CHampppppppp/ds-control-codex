// 扳机的现场状态：最新的 L2 / R2 读数。CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/live.ts 搬来。
// 改动：读数来自 DS Control 的 `liveInput`（`triggers.l2 / r2`）；发给手柄改成本卡的 `triggerAudition`（App 按当前区
// 选频率，也由 App 做振动曲线的换区重发——`HapticPlayback.travel`，同一份 `ZoneResender` 逻辑，所以这里不再重发）。
import type { BridgeClient } from '../bridge'
import type { TriggerCommands } from '../contracts/triggers'
import { travelToZone } from './calibration'
import { toCurveEffect, type TriggerEffect } from './effects'

export type Side = 'L2' | 'R2'
export const SIDES: Side[] = ['L2', 'R2']

/** 最新的扳机读数（0..1）与收到时间；没收到过输入时 at = 0。 */
export const live = { l2: 0, r2: 0, at: 0 }
const listeners = new Set<() => void>()

/** 跟着 `liveInput` 更新读数；返回取消订阅。 */
export function followLive(client: BridgeClient): () => void {
  return client.subscribe((event) => {
    if (event.type !== 'liveInput') return
    live.l2 = event.payload.triggers.l2
    live.r2 = event.payload.triggers.r2
    live.at = performance.now()
    listeners.forEach((f) => f())
  })
}
/** 每来一帧读数调一次。 */
export function onLive(fn: () => void): () => void {
  listeners.add(fn)
  return () => { listeners.delete(fn) }
}

export const reading = (side: Side) => (side === 'L2' ? live.l2 : live.r2)

/** 扳机现在所在的区（0-9），经校准换算。 */
export function zoneAt(analog: number, zones: number[]) {
  return Math.max(0, Math.min(9, Math.floor(travelToZone(analog, zones))))
}

/** A typed trigger command. */
export function trigger<K extends keyof TriggerCommands>(client: BridgeClient, type: K, payload: TriggerCommands[K]['payload']): Promise<TriggerCommands[K]['result']> {
  return client.request<TriggerCommands[K]['result']>(type, payload)
}

/** 两只扳机试听这两个效果（null：这一边停）。 */
export function audition(client: BridgeClient, effects: Partial<Record<Side, TriggerEffect | null>>) {
  const payload: { l2?: TriggerEffect | null; r2?: TriggerEffect | null } = {}
  if ('L2' in effects) payload.l2 = effects.L2 ? toCurveEffect(effects.L2) : null
  if ('R2' in effects) payload.r2 = effects.R2 ? toCurveEffect(effects.R2) : null
  return trigger(client, 'triggerAudition', payload).catch(() => undefined)
}

/** 两个扳机都停（保存的效果不动）。 */
export function releaseTriggers(client: BridgeClient) {
  if (client.isActive) void audition(client, { L2: null, R2: null })
}

/** 导出文件名的主体：去掉路径分隔符与控制字符、开头的点，过长截断；空则用 default。 */
export function fileBase(name: string): string {
  // eslint-disable-next-line no-control-regex
  const s = name.replace(/[\\/:\u0000-\u001f]/g, '_').trim().replace(/^\.+/, '').slice(0, 60).trim()
  return s || 'default'
}
