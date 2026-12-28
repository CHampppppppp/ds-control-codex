// CFG-TRIGGER · 扳机：Workshop「扳机」小页的桥命令（AppBridge+Triggers.swift）和配置里的两块（`triggerEffects`、`triggerUses`）。
import type { TriggerEffect } from '../triggers/effects'
import type { WallHold } from '../triggers/calibration'

/** `local.json` 的 `triggerCalibration`：每个扳机 10 个区的起点（0…1，不递减）和墙测记录。只在这台 Mac 上。 */
export interface LocalCalibration { l2?: number[]; r2?: number[]; measuredAt?: string; holds?: WallHold[] }

/** 效果库里的一项（`triggerEffects.library.<name>`）。 */
export interface LibraryEntry { label?: string; trigger: 'L2' | 'R2' | 'both'; effect: TriggerEffect }
/** 平时（没有别的扳机用途时）两个扳机的效果名（`triggerEffects.global`、`triggerEffects.apps.<bundle id>`）。 */
export interface RestingEffects { l2?: string; r2?: string }
/** `global`: every App's resting effects unless it sets its own side (PROFILE-VIEW §18); an App's `off` is its own 关. */
export interface TriggerEffectsBlock { library?: Record<string, LibraryEntry>; global?: RestingEffects; apps?: Record<string, RestingEffects> }

/** 效果名：`off`、内置预设或效果库里的名字。 */
export const effectNamePattern = /^[a-z0-9][a-z0-9-]{0,39}$/
export const maxLibrary = 64, maxApps = 64

/** 每个扳机用途（Names.triggers），顺序同设置页。 */
export const triggerUses = ['safety-wall-left', 'safety-wall-right', 'press-confirm', 'recording', 'pad-section', 'pad-drawer', 'wheel-approach', 'macro-layer'] as const

/** 本页自己的音圈提示（TriggerZoneCues.swift），经 `triggerEvent` 发。 */
export const triggerEvents = ['wall-hold', 'wall-move', 'calibrated', 'point', 'import', 'export', 'pick', 'grab', 'drop', 'nudge', 'edge'] as const
export type TriggerEvent = typeof triggerEvents[number]

export interface TriggerCommands {
  /** 试听：一边的效果，或 null 停掉这一边；不写的一边不动。 */
  triggerAudition: { payload: { l2?: TriggerEffect | null; r2?: TriggerEffect | null }; result: { auditioning: boolean } }
  triggerCalibration: { payload: { action: 'get' | 'clear' } | { action: 'set'; value: LocalCalibration }; result: { calibration: LocalCalibration } }
  /** open：打开面板选一个 JSON 文件（≤ 256 KiB），取消时 text 为 null。save：存储面板。 */
  triggerFile: { payload: { action: 'open' } | { action: 'save'; name: string; text: string }; result: { text?: string | null; saved?: boolean } }
  triggerEvent: { payload: { name: `trigger-${TriggerEvent}` }; result: { played: boolean } }
}
