// CFG-REMIND · Workshop: going to Workshop from another page with an intent and coming back with the result — the
// reminder list's 「在 Workshop 里新建 / 编辑」 (maintainer: make the voice there, have it go straight into the reminder).
// App.tsx provides it; without it (a component tested alone) opening does nothing.
import { createContext, useContext } from 'react'
import type { WorkshopIntent, WorkshopResult } from './registry'

export interface WorkshopRequest extends WorkshopIntent {
  /** Called with the result before going back. */
  onDone?: (result: WorkshopResult) => void | Promise<void>
}
export type OpenWorkshop = (request: WorkshopRequest) => void

export const WorkshopNavigation = createContext<OpenWorkshop | null>(null)
export const useOpenWorkshop = (): OpenWorkshop | null => useContext(WorkshopNavigation)
