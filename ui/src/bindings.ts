import { isKeyPlan, type Config } from './contracts'
import { macroUses, removeLayer, writeLayer } from './core/profiles'
import { t } from './i18n'

/** `interface`：界面键（pad_*），只在 DS Control 自己的 Profile 里能选。 */
export type BindingCategory = 'mouse' | 'keyboard' | 'builtin' | 'interface' | 'disabled'
export type BindingSelection = {
  category: BindingCategory
  action: string
  mode: 'tap' | 'hold'
  keyCodes: number[]
  text: string
}

// This namespace was never valid for named user macros, including older configs.
const privatePrefix = 'binding:'
const mouseActions = new Set(['mouse_left', 'mouse_right', 'mouse_middle'])
const singleKeys: Record<string, number[]> = {
  return: [36], shift_return: [56, 36], backspace: [51], tab: [48], shift_tab: [56, 48],
  escape: [53], space: [49], arrow_up: [126], arrow_down: [125], arrow_left: [123], arrow_right: [124],
  cmd_tab: [55, 48],
}

export const validBindingText = (value: string): boolean =>
  value.length > 0 && value.length <= 512 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(value)

export function encodeTextAction(value: string): string {
  if (!validBindingText(value)) throw new Error(t('binding.text.error'))
  const bytes = new TextEncoder().encode(value)
  return `text:${btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')}`
}

export function decodeTextAction(action: string): string | null {
  if (!action.startsWith('text:') || !/^text:[A-Za-z0-9_-]+$/.test(action)) return null
  try {
    const encoded = action.slice(5).replace(/-/g, '+').replace(/_/g, '/')
    const bytes = Uint8Array.from(atob(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '=')), character => character.charCodeAt(0))
    const text = new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    return validBindingText(text) && encodeTextAction(text) === action ? text : null
  } catch { return null }
}

/** The skill wheel's 打开: an app's bundle ID, a link, or a file path (the same rule as a macro's `open` step). */
export const validOpenTarget = (value: string) => {
  const size = new TextEncoder().encode(value).length
  if (size < 1 || size > 1024 || /\p{Cc}/u.test(value)) return false
  if (value.startsWith('/') || value.startsWith('~')) return true
  if (value.includes(':')) return /^[A-Za-z][A-Za-z0-9+.-]*:/.test(value)
  return /^[A-Za-z0-9._-]+$/.test(value)
}
const base64url = (value: string) => btoa(String.fromCharCode(...new TextEncoder().encode(value))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')
export function encodeOpenAction(target: string): string {
  if (!validOpenTarget(target)) throw new Error(t('binding.open.error'))
  return `open:${base64url(target)}`
}
export function decodeOpenAction(action: string): string | null {
  if (!/^open:[A-Za-z0-9_-]+$/.test(action)) return null
  try {
    const encoded = action.slice(5).replace(/-/g, '+').replace(/_/g, '/')
    const bytes = Uint8Array.from(atob(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '=')), character => character.charCodeAt(0))
    const target = new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    return validOpenTarget(target) && encodeOpenAction(target) === action ? target : null
  } catch { return null }
}

/** How the action picker shows an action: a named shortcut or a `binding:N` is keyboard, everything else built-in. */
export function selectionFromAction(action: string, config: Config): BindingSelection {
  const text = decodeTextAction(action)
  if (text !== null) return { category: 'builtin', action: 'custom_text', mode: 'tap', keyCodes: [], text }
  if (action === 'none') return { category: 'disabled', action, mode: 'tap', keyCodes: [], text: '' }
  if (mouseActions.has(action)) return { category: 'mouse', action, mode: 'tap', keyCodes: [], text: '' }
  if (action.startsWith('pad_')) return { category: 'interface', action, mode: 'tap', keyCodes: [], text: '' }
  const plan = Object.hasOwn(config.macros, action) ? config.macros[action] : undefined
  if (action.startsWith('user:') || !isKeyPlan(plan) && !singleKeys[action] || action === 'dictation')
    return { category: 'builtin', action, mode: 'tap', keyCodes: [], text: action === 'slash' ? config.slashText : action === 'at' ? config.atText : '' }
  return { category: 'keyboard', action, mode: isKeyPlan(plan) ? plan.mode ?? 'tap' : 'tap', keyCodes: isKeyPlan(plan) ? plan.keyCodes : singleKeys[action], text: '' }
}

// A combo's key may hold a dot (`triggers.hold:cross+circle@1.0`): only the first one splits.
const read = (tree: unknown, path: string): string | undefined =>
  path.split(/\.(.*)/s).slice(0, 2).reduce<unknown>((node, part) => node && typeof node === 'object' ? (node as Record<string, unknown>)[part] : undefined, tree) as string | undefined

/**
 * Writes one binding (`base.cross`, `macro.up`, `triggers.hold:triangle`) into Global or one app's layer.
 * A chosen key combination becomes a private `binding:N` plan; `null` sends an app back to Global.
 */
export function applyBindingSelection(config: Config, path: string, app: string | null, selection: BindingSelection | null): Config {
  const oldAction = read(app ? config.apps?.[app] : config, path)
  let next: Config
  if (selection === null) {
    if (!app) throw new Error(t('binding.global.error'))
    next = removeLayer(config, app, path)
  } else {
    next = structuredClone(config)
    const action = selectedAction(next, selection, oldAction)
    if (app) next = writeLayer(next, app, path, action)
    else {
      const [section, key] = path.split(/\.(.*)/s) as ['base' | 'macro' | 'triggers', string]
      next[section] = { ...next[section], [key]: action }
    }
  }
  return pruneBindings(next)
}

/**
 * The action id `selection` stands for, written into `next` (mutated) where it needs a place: a key combination becomes a
 * private `binding:N` plan, reusing `oldAction`'s when nothing else points at it.
 */
export function selectedAction(next: Config, selection: BindingSelection, oldAction?: string): string {
  let action = selection.action
  if (selection.category === 'disabled') action = 'none'
  else if (selection.category === 'builtin' && ['slash', 'at', 'custom_text'].includes(action)) {
    const legacy = action === 'slash' ? next.slashText : action === 'at' ? next.atText : null
    action = legacy === selection.text ? action : encodeTextAction(selection.text)
  } else if (selection.category === 'keyboard') {
    const { keyCodes, mode } = selection
    if (!keyCodes.length || new Set(keyCodes).size !== keyCodes.length || mode === 'hold' && keyCodes.length !== 1)
      throw new Error(t('binding.keys.error'))
    const reused = oldAction?.startsWith(privatePrefix) && macroUses(next, oldAction).length === 1 ? oldAction : null
    action = reused ?? Array.from({ length: 256 }, (_, index) => `${privatePrefix}${index + 1}`)
      .find(id => !Object.hasOwn(next.macros, id)) ?? ''
    if (!action) throw new Error(t('binding.full.error'))
    // XP-104: what the App sent stays with it, so the other system's keys are kept (`core/keyPlans.ts`).
    const before = next.macros[action]
    next.macros[action] = { keyCodes: [...keyCodes], mode, ...(isKeyPlan(before) && before.asRead ? { asRead: before.asRead } : {}) }
  }
  return action
}

/** Drops `binding:N` plans nothing points at any more; a deleted combo in the trash still holds its own. */
/** Notes when the card at `path` was edited (now), or forgets it (`null`). Global only. */
export function stamp(config: Config, path: string, at: number | null = Math.floor(Date.now() / 1000)): Config {
  const editedAt = { ...config.editedAt }
  if (at === null) delete editedAt[path]; else editedAt[path] = at
  const next: Config = { ...config, editedAt }
  if (!Object.keys(editedAt).length) delete next.editedAt
  return next
}

export function pruneBindings(config: Config): Config {
  const used = new Set<unknown>()
  const walk = (value: unknown): void => {   // anywhere: keys, every wheel's droplets, the Return guard, the trash
    if (typeof value === 'string') used.add(value)
    else if (value && typeof value === 'object') Object.values(value).forEach(walk)
  }
  walk({ ...config, macros: undefined })
  for (const id of Object.keys(config.macros ?? {})) if (id.startsWith(privatePrefix) && !used.has(id)) delete config.macros[id]
  return config
}
