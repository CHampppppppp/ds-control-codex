// CFG-LIGHT · 灯：页面这边读配置里的 `light` 块、算亮度（和 LightStates.swift 的 `LightLook.scale` 同一个公式，画图用），
// 以及小页和设置页共用的预览、写回。
import { useEffect, useRef } from 'react'
import type { BridgeClient } from '../bridge'
import type { DSControlModel } from '../hooks/useDSControl'
import type { SettingRow } from '../contracts'
import type { LightBlock, LightCommands, LightEffect, LightLook, LightStateDefault } from '../contracts/lights'
import { t } from '../i18n'
import { LIGHT_OFF } from './palette'
import { currentTheme } from '../theme/current'
import { same } from '../core/profiles'

export const effectLabels: Record<LightEffect | 'inherit', string> = { solid: t('light.effect.solid.name'), breathe: t('light.effect.breathe.name'), reactive: t('light.effect.reactive.name'), blink: t('light.effect.blink.name'), inherit: t('light.effect.inherit.name') }

export function lightBlock(model: DSControlModel): LightBlock {
  return ((model.envelope?.config ?? model.draft)?.light ?? {}) as LightBlock
}
/** 每个状态的出厂灯（原生 `light.states` 行的 `defaults`），按出厂优先级。 */
export function stateDefaults(model: DSControlModel): LightStateDefault[] {
  const row = model.envelope?.catalog.settings?.find(r => r.path === 'light.states') as (SettingRow & { defaults?: LightStateDefault[] }) | undefined
  return row?.defaults ?? []
}
/** 一个状态现在的灯：用户改过的，或出厂的。 */
export function lookOf(model: DSControlModel, name: string): LightLook | null {
  return lightBlock(model).states?.[name] ?? stateDefaults(model).find(s => s.name === name)?.look ?? null
}
export function priorityOf(model: DSControlModel): string[] {
  return lightBlock(model).priority ?? stateDefaults(model).map(s => s.name)
}
export const labelOf = (model: DSControlModel, name: string) => stateDefaults(model).find(s => s.name === name)?.label ?? name

/** 一样的灯（比较时数值按 JSON 比，不看键的顺序：原生按字母排，页面改过的按改的顺序；TB-01）。 */
export const sameLook = (a: LightLook | null | undefined, b: LightLook | null | undefined) =>
  !!a && !!b && same(normalize(a), normalize(b))
function normalize(look: LightLook): LightLook {
  const { duration, ...rest } = look
  return { ...rest, ...(duration == null ? {} : { duration }) }
}

/** 这一刻的亮度（0–1），同原生：常亮 max；呼吸 min…max 正弦；跟音量 min + (max − min)·音量^curve；闪烁 duty 内 max。 */
export function brightnessAt(look: LightLook, t: number, voice = 0.5 + 0.5 * Math.sin(2 * Math.PI * t / 1.5)): number {
  switch (look.effect === 'inherit' ? 'solid' : look.effect) {
    case 'breathe': return look.min + (look.max - look.min) * (0.5 + 0.5 * Math.sin(2 * Math.PI * t / look.period))
    case 'reactive': return look.min + (look.max - look.min) * Math.pow(Math.min(1, Math.max(0, voice)), look.curve)
    case 'blink': { const phase = ((t / look.period) % 1 + 1) % 1; return phase < look.duty ? look.max : look.min }
    default: return look.max
  }
}

/** 这个灯在手柄上实际是什么颜色：自己的，或者（沿用时）优先级里它下面第一个有颜色的状态的。 */
/**
 * TASTE-605 (`light.followTheme`): the colour 「正常」 takes from the worn theme, its 光 — the one native reports it wears
 * (a 方案 may wear its own), else the page's. null while the switch is off: every colour is the look's own, as before.
 */
export function themeLight(model: DSControlModel): string | null {
  if (lightBlock(model).followTheme !== true) return null
  return model.snapshot?.theme?.theme.colors.acid ?? currentTheme().colors.acid
}
export function shownColor(model: DSControlModel, name: string, look: LightLook): string {
  const theme = themeLight(model)
  if (name === 'normal' && theme) return theme
  if (look.color !== 'inherit') return look.color
  const order = priorityOf(model)
  for (const below of order.slice(order.indexOf(name) + 1)) {
    if (below === 'normal' && theme) return theme
    const color = lookOf(model, below)?.color
    if (color && color !== 'inherit') return color
  }
  return LIGHT_OFF
}

export const players = (pattern: string) => [...pattern].map(c => c === '1')

/** A typed light command. */
export function lightRequest<K extends keyof LightCommands>(client: BridgeClient, type: K, payload: LightCommands[K]['payload']): Promise<LightCommands[K]['result']> {
  return client.request<LightCommands[K]['result']>(type, payload)
}

/**
 * 预览：`look` 不为 null 且 `on` 时，每 0.5 秒把它交给 App（租期 1.5 秒）；关掉、换成 null、卸载时立刻告诉 App 结束。
 * 所以翻走小页、离开 Workshop、窗口关了，手柄都回到真实的灯；断开手柄时 App 自己清掉。
 */
export function useLightPreview(client: BridgeClient, look: LightLook | null, on: boolean) {
  const latest = useRef(look)
  latest.current = look
  const live = on && !!look && client.isActive
  useEffect(() => {
    if (!live) return
    const send = () => { if (latest.current) void lightRequest(client, 'lightPreview', { look: latest.current }).catch(() => undefined) }
    send()
    const timer = window.setInterval(send, 500)
    return () => { window.clearInterval(timer); if (client.isActive) void lightRequest(client, 'lightPreview', { look: null }).catch(() => undefined) }
  }, [live, client])
  // A changed look goes out at once, not on the next tick.
  useEffect(() => { if (live && look) void lightRequest(client, 'lightPreview', { look }).catch(() => undefined) }, [live, look, client])
}

/** 本页是不是正在显示（Workshop 的小页翻走时只是 `hidden`，不卸载）。 */
export function useShown(ref: React.RefObject<HTMLElement | null>, onChange: (shown: boolean) => void) {
  const report = useRef(onChange)
  report.current = onChange
  useEffect(() => {
    const node = ref.current
    if (!node) return
    const check = () => report.current(!node.closest('[hidden]'))
    check()
    const observer = new MutationObserver(check)
    for (let at: HTMLElement | null = node.parentElement; at; at = at.parentElement) observer.observe(at, { attributes: true, attributeFilter: ['hidden'] })
    return () => observer.disconnect()
  }, [ref])
}
