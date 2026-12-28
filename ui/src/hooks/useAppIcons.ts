import { useCallback, useEffect, useRef, useState } from 'react'
import type { BridgeClient } from '../bridge'

/**
 * The Apps' own icons, as data URLs by App id. `load` asks native for those not asked for yet, one after another: the page
 * shows at once and each icon comes in when it is there. What came stays for as long as the page does; an App without one
 * is not asked for again, a request that failed is.
 */
export function useAppIcons(client: BridgeClient) {
  const [icons, setIcons] = useState<Record<string, string>>({})
  const asked = useRef(new Set<string>()), last = useRef(Promise.resolve()), mounted = useRef(true)
  useEffect(() => { mounted.current = true; return () => { mounted.current = false } }, [])
  const load = useCallback((ids: string[]) => {
    for (const id of ids) {
      if (asked.current.has(id)) continue
      asked.current.add(id)
      last.current = last.current.then(async () => {
        if (!mounted.current) return
        try {
          const { url } = await client.request<{ url: string | null }>('getAppIcon', { id })
          if (url && mounted.current) setIcons(previous => ({ ...previous, [id]: url }))
        } catch { asked.current.delete(id) }
      })
    }
  }, [client])
  return [icons, load] as const
}
