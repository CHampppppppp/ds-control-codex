// AC-SAFE: 恢复出厂设置 from the page. `factoryReset` only asks the App for the physical confirmation and answers at
// once; how it ends comes from `factoryResetState`, polled. Nothing the page sends can confirm.
import { useCallback, useEffect, useRef, useState } from 'react'
import { useBridge } from '../workshop/bridge'
import type { FactoryResetState } from '../contracts/reset'

export const factoryResetPoll = { running: 250, idle: 1000 }

export function useFactoryReset(enabled = true, onDone?: () => void) {
  const client = useBridge()
  const [state, setState] = useState<FactoryResetState | null>(null)
  const wake = useRef<() => void>(() => undefined)
  const done = useRef(onDone); done.current = onDone
  useEffect(() => {
    if (!enabled || !client.isActive) return
    let stopped = false, timer: ReturnType<typeof setTimeout> | undefined, running = false, lastAt: string | undefined
    const read = async () => {
      timer = undefined
      try {
        const next = await client.request<FactoryResetState>('factoryResetState', {})
        if (stopped) return
        if (lastAt !== undefined && next.last && next.last.at !== lastAt && next.last.outcome === 'done') done.current?.()
        lastAt = next.last?.at ?? ''
        running = next.running
        setState(next)
      } catch { /* the next read tries again */ }
      if (!stopped) timer = setTimeout(read, running ? factoryResetPoll.running : factoryResetPoll.idle)
    }
    wake.current = () => { if (timer !== undefined) { clearTimeout(timer); void read() } }
    void read()
    return () => { stopped = true; if (timer !== undefined) clearTimeout(timer); wake.current = () => undefined }
  }, [client, enabled])
  const start = useCallback(async () => {
    const result = await client.request<{ started: boolean }>('factoryReset', {}).catch(() => ({ started: false }))
    wake.current()
    return result.started
  }, [client])
  return { state, start }
}
