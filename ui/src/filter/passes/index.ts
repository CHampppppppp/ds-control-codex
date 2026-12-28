// FILTER: the algorithms by id. Each filter is written once, in its own file, for every theme (brief §2.1).
import type { FilterId } from '../model'
import type { FilterDef } from '../pipeline'
import { pixel } from './pixel'
import { ascii } from './ascii'
import { comic } from './comic'
import { oil } from './oil'
import { real } from './real'

export const filterDefs: Partial<Record<FilterId, FilterDef>> = { pixel, ascii, comic, oil, real }

export const filterDef = (id: FilterId): FilterDef | undefined => filterDefs[id]

/** The drawing a chain asks the view for: 'real' when a step asks for it, else the theme's own. */
export const drawingOf = (ids: readonly FilterId[]): 'theme' | 'real' => ids.some(id => filterDefs[id]?.drawing === 'real') ? 'real' : 'theme'

/** Whether anything in `chain` changes with time alone (the stage then keeps drawing). None does yet. */
export const animatedChain = (ids: readonly FilterId[]): boolean => ids.some(id => filterDefs[id]?.animated)
