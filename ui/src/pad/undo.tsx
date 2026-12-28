// 3.14「已生效 · 撤销」：改了马上生效的设置登记一次怎么撤销；5 秒后消失，期间 △ 或点「撤销」撤回。
import { createContext, useContext, useSyncExternalStore } from 'react'

export interface UndoOffer { id: number; label: string; undo: () => void }

export class UndoStore {
  private offer: UndoOffer | null = null
  private timer: ReturnType<typeof setTimeout> | null = null
  private listeners = new Set<() => void>()
  private counter = 0
  constructor(private lifetime = 5000) {}
  subscribe = (listener: () => void) => { this.listeners.add(listener); return () => { this.listeners.delete(listener) } }
  get = () => this.offer
  private set(offer: UndoOffer | null) {
    this.offer = offer
    for (const listener of this.listeners) listener()
  }
  /** 登记一次刚生效的改动。新的改动替换旧的（只撤销最近的一次）。 */
  show(label: string, undo: () => void) {
    if (this.timer) clearTimeout(this.timer)
    this.set({ id: ++this.counter, label, undo })
    this.timer = setTimeout(() => this.dismiss(), this.lifetime)
  }
  dismiss() { if (this.timer) clearTimeout(this.timer); this.timer = null; this.set(null) }
  /** 有提示就撤销并返回 true。 */
  run(): boolean {
    const offer = this.offer
    if (!offer) return false
    this.dismiss()
    offer.undo()
    return true
  }
}

const UndoContext = createContext<UndoStore | null>(null)
export const UndoProvider = UndoContext.Provider
/** 页面用：`offer('光标速度 1600 → 1800', () => …)`。没有外层（单独测一个组件）时什么也不做。 */
export function useUndo(): (label: string, undo: () => void) => void {
  const store = useContext(UndoContext)
  return (label, undo) => store?.show(label, undo)
}
export function useUndoOffer(store: UndoStore) { return useSyncExternalStore(store.subscribe, store.get, store.get) }
