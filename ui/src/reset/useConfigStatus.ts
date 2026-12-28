// AC-SAFE: the configuration's status (warnings, the last change made in config.json from outside, the last history
// write that failed), read by polling while a page shows it.
import { useEffect, useState } from 'react'
import { useBridge } from '../workshop/bridge'
import type { ConfigStatus } from '../contracts/reset'

export const configStatusPoll = 2000

export function useConfigStatus(enabled = true): ConfigStatus | null {
  const client = useBridge()
  const [status, setStatus] = useState<ConfigStatus | null>(null)
  useEffect(() => {
    if (!enabled || !client.isActive) return
    let stopped = false
    const read = () => void client.request<ConfigStatus>('configStatus', {}).then(next => { if (!stopped) setStatus(next) }).catch(() => undefined)
    read(); const timer = setInterval(read, configStatusPoll)
    return () => { stopped = true; clearInterval(timer) }
  }, [client, enabled])
  return status
}
