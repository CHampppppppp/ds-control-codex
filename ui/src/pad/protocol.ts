// 规范第 7 节「导航事件协议」：类型在 contracts.ts，消息检查在 bridge.ts（PAD-NATIVE）。这里只放手柄层自己用的接法。
import { padEvent, type BridgeClient } from '../bridge'
import type { PadClaim, PadCue, PadEvent, PadFocusKind, PadKey, PadTriggerFeel } from '../contracts'

export type { PadCue, PadEvent, PadFocusKind, PadKey, PadTriggerFeel } from '../contracts'
export type PadDirection = 'up' | 'down' | 'left' | 'right'
/** 手柄层认的键就是协议里的 PadKey（第二版有 L2 / R2 小分页 `prevSection` / `nextSection`，没有 `expand` 了）。 */
export type PadInput = PadKey
/** 收导航事件：主窗口是 `client.onPad`，随手记面板的网页没有桥，用 `listenWindow`。 */
export type PadListen = (listener: (event: PadEvent) => void) => () => void

type Receiver = { receive: (message: unknown) => void }
/**
 * 随手记面板的网页（8.1）：面板用 `window.__dsControl.receive(...)` 发导航事件（和主窗口同样的信封）。
 * 在接收口外面套一层，导航消息交给手柄层，其余原样交回去。
 */
export function listenWindow(target: { __dsControl?: Receiver } = window as unknown as { __dsControl?: Receiver }): PadListen {
  return listener => {
    const host = target.__dsControl
    if (!host) return () => undefined
    const original = host.receive
    const receive = (message: unknown) => {
      const pad = message && typeof message === 'object' && !Array.isArray(message) && !('id' in message) ? padEvent(message as Record<string, unknown>) : null
      if (pad) listener(pad); else original(message)
    }
    host.receive = receive
    return () => { if (host.receive === receive) host.receive = original }
  }
}

/** 7.2 界面 → Swift。都不等回复；窗口暂停时什么也不做。`ready` 只有主窗口有（面板网页自己发 padReady）。 */
export interface PadSender {
  cue(cue: PadCue, pan: number): void
  focus(kind: PadFocusKind): void
  text(action: 'begin' | 'end'): void
  ready?(ready: boolean): void
  /** The buttons the page takes for itself (`usePadButton`); [] gives them back. Main window only. */
  claim?(buttons: PadClaim[]): void
  /** M2: R2's feel for the focused control (a head R2 opens: 'drawer'). */
  trigger?(r2: PadTriggerFeel): void
}
export function padSender(client: BridgeClient): PadSender {
  const send = (type: string, payload: object) => { if (client.isActive) void client.request(type, payload).catch(() => undefined) }
  return {
    cue: (cue, pan) => send('padCue', { cue, pan: Math.max(-1, Math.min(1, Math.round(pan * 100) / 100)) }),
    focus: kind => send('padFocus', { kind }),
    text: action => send('padText', { action }),
    ready: ready => send('padReady', { ready }),
    claim: buttons => send('padClaim', { buttons }),
    trigger: r2 => send('padTrigger', { r2 }),
  }
}

/** 7.3 键盘模拟：和手柄事件进同一个处理函数。 */
export const keyboardPad: Record<string, PadInput> = {
  ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Enter: 'confirm', Escape: 'back',
  t: 'primary', o: 'options', q: 'prevTab', e: 'nextTab', '[': 'prevSection', ']': 'nextSection', h: 'home',
}
