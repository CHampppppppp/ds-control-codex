// TASTE-206: what the player is using right now (controller or keyboard) and whether ✕ and ○ are swapped. The pad
// layer provides it; every key glyph reads it, so a hint shows the key that actually does the thing.
import { createContext, useContext } from 'react'
import type { PadSource } from './engine'

export interface InputMode { source: PadSource; swapConfirm: boolean }

export const InputModeContext = createContext<InputMode>({ source: 'keyboard', swapConfirm: false })
export const useInputMode = (): InputMode => useContext(InputModeContext)
