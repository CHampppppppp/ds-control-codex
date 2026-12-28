import { useEffect, useRef, useState } from 'react'
import type { LayerFacts } from '../contracts'
import type { DSControlModel } from './useDSControl'

export interface KeyFactsState {
  /** Each app's keys, by bundle id, as native's describer says them for the draft. */
  layers: Record<string, LayerFacts>
  /** PF-01: Global's own keys (where it differs from Global as shipped). */
  global: LayerFacts
  /** The draft has changed into one native refuses (or could not be asked about): these are the last facts. */
  stale: boolean
}

/**
 * AC-COVER B2: what native says each app's keys are (`describeKeys`, the describer `dsctl keys` reads too), for the
 * draft the page shows. Asked at once when the page opens and whenever a configuration arrives, and 400 ms after the
 * last edit otherwise; a reply older than one already shown is dropped. null until the first facts arrive.
 */
export function useKeyFacts(model: DSControlModel): KeyFactsState | null {
  const { fullDraft: draft, envelope } = model
  const ask = useRef(model.describeKeys)
  ask.current = model.describeKeys
  const [facts, setFacts] = useState<KeyFactsState | null>(null)
  const sent = useRef(0), shown = useRef(0), asked = useRef<string | null>(null), mounted = useRef(true)
  const revision = envelope ? `${envelope.revision.sessionID}:${envelope.revision.counter}` : null
  useEffect(() => { mounted.current = true; return () => { mounted.current = false } }, [])
  useEffect(() => {
    if (!draft) return
    const request = () => {
      const ticket = ++sent.current
      const answer = (valid: boolean, layers?: Record<string, LayerFacts>, global?: LayerFacts) => {
        if (!mounted.current || ticket < shown.current) return
        shown.current = ticket
        setFacts(previous => valid && layers ? { layers, global: global ?? { entries: [], inherited: [] }, stale: false } : previous && { ...previous, stale: true })
      }
      ask.current(draft).then(reply => reply.valid ? answer(true, reply.layers, reply.global) : answer(false), () => answer(false))
    }
    // A configuration just arrived (or the page just opened): no edit to wait for.
    if (asked.current !== revision) { asked.current = revision; request(); return }
    const timer = setTimeout(request, 400)
    return () => clearTimeout(timer)
  }, [draft, revision])
  return facts
}
