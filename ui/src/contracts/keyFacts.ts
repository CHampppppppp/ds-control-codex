import type { FieldError } from './config'

/**
 * AC-COVER B2: what native's one describer of an app's keys (`KeyFacts`, the same one `dsctl keys` reads) says. The
 * page sends its draft (`describeKeys`) and arranges what comes back; it does not work out an app's keys itself.
 */
/** `press` is a plain press (not labelled); `l1` is holding L1 first (the L1 layer); `touch` a touchpad region. */
export type KeyPattern = 'press' | 'double' | 'hold' | 'l1' | 'chord' | 'seq' | 'touch'
export interface KeyFact {
  /** Where it is stored: `base.l2`, `macro.cross`, `triggers.double:triangle` (a combo as the draft spells it). */
  path: string
  /** The key it hangs on (`l2`, `triangle`, `touchpad`, `leftStickUp`): the last key of a chord or a sequence. */
  key: string
  pattern: KeyPattern
  /** The combo's key, when the place is more than one key's pattern (a chord, a sequence, a timed hold, a region). */
  combo?: string
  /** What it does there (`none` where the app turns off what Global does). */
  action: string
  /** What Global (for DS Control's base keys: its shipped key) does there, when this replaces something. */
  was?: string
  /** The app's own, Global's, or DS Control's shipped interface key. */
  source: 'own' | 'global' | 'selfDefault'
  /** Not the app's own: a plain press it takes from Global or the shipped keys. */
  inherited?: boolean
}
/** One app: the keys it sets itself (`entries`, the number on its card) and every plain press it takes (`inherited`). */
export interface LayerFacts { entries: KeyFact[]; inherited: KeyFact[] }
/** PF-01: `global` is Global's own keys, where it differs from Global as shipped (the 方案 board's 全局). */
export type KeyFactsReply = { valid: true; layers: Record<string, LayerFacts>; global?: LayerFacts } | { valid: false; fields: FieldError[] }
