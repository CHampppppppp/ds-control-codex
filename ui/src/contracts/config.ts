// CFG-CORE · 配置: the configuration, its envelope and catalog.
import type { WheelSlot } from '../core/wheel'
import type { ThemeBlock } from '../theme/stored'
import type { FilterBlock } from '../filter/stored'
/**
 * AC-CORE: `counter` moves on every commit and every write of local.json, so two quick local writes are still told
 * apart; `version` is the content hash of config.json (the base an agent's commit names). The counter decides
 * whether the page is current; `version` is optional because the App sent none before AC-CORE.
 */
export interface Revision { sessionID: string; counter: number; version?: string }
export interface FieldError { path: string; message: string }
export interface BridgeError { code: string; message: string; fields: FieldError[] }
/** Ordered physical keys (modifiers first); `hold` keeps a single key down while the input is held. */
export interface KeyPlan {
  keyCodes: number[]; mode?: 'tap' | 'hold'
  /** XP-104: the plan as the App sent it and the codes the page made of it (`core/keyPlans.ts`); never sent back. */
  asRead?: { stored: { keyCodes?: number[]; keys?: string[] | Partial<Record<'mac' | 'win', string[]>>; mode?: 'tap' | 'hold' }; codes: number[] }
}
/** One step of a user macro: a shortcut, a pause in ms, typed text, or a link / file / app bundle ID to open. */
export type MacroStep = { key: KeyPlan } | { delay: number } | { text: string } | { open: string }
export type Macro = KeyPlan | { steps: MacroStep[] }
export const isKeyPlan = (macro: Macro | undefined): macro is KeyPlan => !!macro && ('keyCodes' in macro || 'keys' in macro)
export interface Config extends ConfigBlocks {
  schemaVersion: number
  base: Record<string, string>
  macro: Record<string, string>
  /** Also holds `binding:N`, a key combination bound directly to one input. */
  macros: Record<string, Macro>
  parameters: Record<string, number | boolean | string>
  slashText: string
  atText: string
  /** `gesture:input` → action, e.g. `hold:triangle`, `chord:cross+circle`, `seq:l1+l2>up,up`, `tap:touchpadLeft`. */
  triggers?: Record<string, string>
  /** Deleted combos (trigger key → Global and per-app actions), kept so they can be restored. */
  /** Deleted combos by trigger key; deleted user macros (design 14) by `macros.user:<name>`. */
  trash?: Record<string, { action?: string; apps?: Record<string, string>; macro?: Macro }>
  /** TASTE-105: the theme worn and the player's own themes; absent means 晴空 and none of one's own. */
  theme?: ThemeBlock
  /** FILTER: the chain laid over the 3D views and the player's saved chains; absent means the empty chain. */
  filter?: FilterBlock
  /** When each card (`base.cross`, `triggers.hold:cross`) was last edited, Unix seconds; only for sorting. */
  editedAt?: Record<string, number>
  /** What the Enter guard sends once confirmed; default `return`. */
  returnGuard?: string
  /** bundle ID → only what differs from Global. */
  /** TASTE-605: `theme` is the Profile's own theme (a theme's id; absent: 「不换」), not a layer over Global's. */
  apps?: Record<string, Partial<Pick<Config, 'base' | 'macro' | 'triggers' | 'returnGuard' | 'parameters'>> & { theme?: string; /** Issue 32: false = turned off, Global applies; absent = on. */ enabled?: boolean }>
  /** bundle ID → whether DS Control hands the controller to it while it is in front (Global only). */
  handBack?: Record<string, boolean>
  /** TSK-WHEEL: the skill wheel (Global only; every app uses it). */
  wheel?: Partial<Record<WheelSlot, WheelCell>>
}
/** One droplet: an action, or (first level only) a folder of up to six more. */
export interface WheelCell { symbol?: string; image?: string; name: string; action?: string; folder?: Partial<Record<WheelSlot, WheelCell>> }
export interface InstalledApplication { id: string; name: string; path: string }
export interface Slot { id: string; label: string; allowedActions: string[] }
export interface Catalog {
  baseSlots: Slot[]; macroSlots: Slot[]
  actions: { id: string; label: string }[]
  macroIDs: string[]; keyCodes: { code: number; label: string }[]
  /** XP-104: plans this system has nothing for (written on the other one); absent from older native builds. */
  keysElsewhere?: string[]
  /** Slots that fire on release, so a held key plan cannot be kept down there. */
  holdUnsupportedSlots?: { base: string[]; macro: string[] }
  parameters: { path: string; label: string; kind: 'number' | 'boolean'; min: number | null; max: number | null; options?: number[] }[]
  readOnlyGestures: { id: string; label: string; description: string }[]
  /** FACTORY: shortcuts every install has, trigger → action; absent from older native builds. */
  factoryShortcuts?: Record<string, string>
  /** Actions the Enter guard may send instead of Return; absent from older native builds. */
  returnGuardActions?: string[]
  /**
   * TSK-PAD-NATIVE step 2: DS Control's own Profile (`config.apps[id]`). Show `defaults` under the user's changes and
   * save only the slots that differ from it; slots it leaves out follow Global. Absent from older native builds.
   * Its `baseSlots` add `leftStick` / `rightStick` and allow the interface keys (`pad_*`), which no other slot does.
   */
  selfProfile?: { id: string; defaults: Partial<Pick<Config, 'base'>>; baseSlots: Slot[] }
  /** CFG-CORE: the rows of the configuration blocks; absent from older native builds. */
  settings?: SettingRow[]
}
/**
 * CFG-CORE: one row of a configuration block (`haptics`, `light`, `dictation` …), from the native `catalog.settings`.
 * `path` is where it sits in `Config` (`light.meter.gateDB`); the page renders the row from this alone.
 */
export interface SettingRow {
  path: string; label: string
  kind: 'boolean' | 'number' | 'choice' | 'text' | 'color'
  min?: number | null; max?: number | null; step?: number; optional?: boolean
  pattern?: string; options?: { value: string; label: string }[]
}
/** CFG-CORE: the blocks moved in from flags and UserDefaults (Global only; all optional, absent from older builds). */
export type ConfigBlocks = Partial<Record<'haptics' | 'light' | 'triggerUses' | 'triggerEffects' | 'dictation' | 'appearance' | 'handBackRules' | 'input' | 'wheels', Record<string, unknown>>>
export interface ConfigEnvelope {
  revision: Revision; config: Config; defaults: Config; source: 'builtIn' | 'file'
  diagnostics: FieldError[]; startupOverrides: { path: string; value: unknown }[]; catalog: Catalog
  /** How the 3D controller is drawn; absent from older native builds. */
  appearance?: { shell: string; follow: boolean }
}
export interface RefreshResult {
  connection: { outcome: 'connected' | 'notDetected' | 'ambiguous' | 'failed' | 'handedBack'; hidCount: number; error: BridgeError | null }
  configuration: { outcome: 'reloaded' | 'retained'; error: BridgeError | null; revision: Revision }
  finishedAt: string; cleanupPending: boolean
}
export const sameRevision = (a: Revision, b: Revision): boolean => a.sessionID === b.sessionID && a.counter === b.counter
