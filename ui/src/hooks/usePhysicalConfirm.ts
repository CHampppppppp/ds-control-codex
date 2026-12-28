// PICK-GUARD: the physical confirmation's state for a page. Read by polling (as the Lab reads its samples): often while a
// request waits, so the dials follow the hand, and slowly otherwise. Owners (PICK-AGENT, AC-SAFE) start their own
// requests in the App; a page here only shows them, cancels, or starts the Lab's trial.
import { useCallback, useEffect, useRef, useState } from 'react'
import { useBridge } from '../workshop/bridge'
import type { PhysicalConfirmCommands, PhysicalConfirmState } from '../contracts/physical-confirm'

export const physicalConfirmPoll = { active: 33, idle: 500 }

export function usePhysicalConfirm(enabled = true) {
  const client = useBridge()
  const [state, setState] = useState<PhysicalConfirmState | null>(null)
  const wake = useRef<() => void>(() => undefined)
  const request = useCallback(<K extends keyof PhysicalConfirmCommands>(type: K) =>
    client.request<PhysicalConfirmCommands[K]['result']>(type, {}), [client])

  useEffect(() => {
    if (!enabled || !client.isActive) return
    let stopped = false, timer: ReturnType<typeof setTimeout> | undefined, active = false
    const read = async () => {
      timer = undefined
      try {
        const next = await request('physicalConfirmState')
        if (stopped) return
        active = next.active
        setState(next)
      } catch { /* the next read tries again */ }
      if (!stopped) timer = setTimeout(read, active ? physicalConfirmPoll.active : physicalConfirmPoll.idle)
    }
    wake.current = () => { if (timer !== undefined) { clearTimeout(timer); void read() } }
    void read()
    return () => { stopped = true; if (timer !== undefined) clearTimeout(timer); wake.current = () => undefined }
  }, [client, enabled, request])

  const cancel = useCallback(() => { void request('physicalConfirmCancel').catch(() => undefined).then(() => wake.current()) }, [request])
  /** The Lab's 试一次: a request that confirms nothing. */
  const trial = useCallback(async () => {
    const result = await request('physicalConfirmTrial').catch(() => ({ started: false }))
    wake.current()
    return result.started
  }, [request])
  return { state, cancel, trial }
}
