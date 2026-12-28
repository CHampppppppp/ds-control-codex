// CFG-LIGHT · 灯：配置里的 `light` 块（状态表、优先级、外部脚本用哪个状态、每个 App 的正常颜色）和 Workshop「灯光」小页的桥命令
// （AppBridge+Light.swift）。默认的灯来自原生 `catalog.settings` 里 `light.states` 那一行的 `defaults`，页面不另存一份。

export const lightEffects = ['solid', 'breathe', 'reactive', 'blink'] as const
export type LightEffect = typeof lightEffects[number]

/** 一个状态的灯（`light.states.<状态>`）。`inherit`：用优先级里下一个亮着的状态的。 */
export interface LightLook {
  color: string | 'inherit'
  effect: LightEffect | 'inherit'
  /** 呼吸、闪烁的周期（秒，0.1–30）。 */
  period: number
  /** 亮度范围 0–1：呼吸、跟音量在两者之间，闪烁亮时 max、暗时 min，常亮用 max。 */
  min: number
  max: number
  /** 跟音量：亮度 = min + (max − min) × 音量^curve（0.2–5）。 */
  curve: number
  /** 闪烁：每个周期里亮的比例（0.05–0.95）。 */
  duty: number
  /** 提示类状态（进出宏层、外部脚本）亮多久（秒）；不写：跟着它的起因。 */
  duration?: number
  /** 5 颗玩家灯，从左到右 `0` / `1`；`inherit` 同颜色。 */
  player: string | 'inherit'
}

/** 原生给的一个状态：名字、中文名、是不是提示类（有持续时间）、出厂的灯。顺序就是出厂优先级。 */
export interface LightStateDefault { name: string; label: string; timed: boolean; look: LightLook }

export interface LightBlock {
  enabled?: boolean; hid?: boolean; breathe?: boolean; reactive?: boolean
  brightness?: number; playerLEDs?: boolean; micLED?: 'off' | 'on' | 'pulse'; lowBatteryPercent?: number
  states?: Record<string, LightLook>
  priority?: string[]
  agent?: Partial<Record<'done' | 'approval' | 'error', string>>
  apps?: Record<string, { normal: string }>
  /** TASTE-605: 「正常」 takes the worn theme's 光 and changes with it (absent: off, as before). */
  followTheme?: boolean
}

export const colorPattern = /^#[0-9a-f]{6}$/
export const playerPattern = /^[01]{5}$/
export const maxLightApps = 64
/** 有效范围，和原生一致（Configuration+Light.swift）。 */
export const lookRanges = { period: [0.1, 30], min: [0, 1], max: [0, 1], curve: [0.2, 5], duty: [0.05, 0.95], duration: [0.05, 30] } as const

export interface LightCommands {
  /** 在手柄上预览这个灯 `lease` 秒（页面每 0.5 秒续一次）；null 立刻结束。总开关关着时不盖过橙色。 */
  lightPreview: { payload: { look: LightLook | null }; result: { previewing: boolean; lease?: number } }
}
