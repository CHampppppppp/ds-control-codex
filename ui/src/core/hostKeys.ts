// XP-104 (design.md §4.1): key caps for the system the App runs on, from the shared key table. The configuration
// still stores macOS key codes (schema 1); a cap's code stays the same, only what it is called changes: on Windows
// the Primary key is Ctrl, Alt is Alt, and the System key (the Windows key, which a Mac does not have) is Win.
import { keyRows, type KeyModifierRole, type KeyRow } from './keyCatalog.generated'
import { hostKeyLabels, type HostVariant } from '../contracts/bridge.generated'

export type HostSystem = HostVariant

/** The App's window says it before the page's scripts run (AppWindowLanguage.script), as much text is read once at load. */
const told = (globalThis as { __dsControlLanguage?: { system?: unknown } }).__dsControlLanguage?.system
let current: HostSystem = told === 'win' ? 'win' : 'mac'
/** Set again from what the App reports about itself; the page defaults to macOS. */
export function setHostSystem(system: HostSystem): void { current = system }
export function hostSystem(): HostSystem { return current }

// XP-117: the cap names are contracts/bridge.json's `keyLabels`, the same table the App's `hello` reads from.
const capByRole: Record<HostSystem, Partial<Record<KeyModifierRole, string>>> = hostKeyLabels

/** The table's rows a keyboard on `system` has. */
export function hostKeyRows(system: HostSystem = current, rows: readonly KeyRow[] = keyRows): KeyRow[] {
  return rows.filter(row => (system === 'mac' ? row.mac : row.win) !== null)
}

/** What a modifier cap reads on `system`, or `fallback` for any other key (and for a key that system lacks). */
export function hostCapLabel(macCode: number, fallback: string, system: HostSystem = current, rows: readonly KeyRow[] = keyRows): string {
  // XP-104: a key a Mac lacks has a code of the page's own (`core/keyPlans.ts`): its row by position.
  const row = macCode >= 1000 && rows === keyRows ? rows[macCode - 1000] : rows.find(item => item.mac === macCode)
  if (!row?.modifier) return fallback
  if ((system === 'mac' ? row.mac : row.win) === null) return fallback
  return capByRole[system][row.modifier] ?? fallback
}

/** Caps other than the modifiers that a PC keyboard prints differently, by macOS key code. */
const winCaps: Readonly<Record<number, string>> = { 36: 'enter', 51: 'back', 71: 'num', 114: 'ins' }
export const hostCap = (macCode: number, fallback: string): string => (current === 'win' ? winCaps[macCode] : undefined) ?? hostCapLabel(macCode, fallback)

/** The other code that is the same key here: on Windows ⌃ is the Ctrl that ⌘ already is. */
const winTwins: Readonly<Record<number, number>> = { 54: 62, 55: 59 }
export const hostTwin = (macCode: number): number | undefined => current === 'win' ? winTwins[macCode] : undefined

/** The key shortcuts are held with (⌘, or Ctrl on Windows), and no other of the two. */
export const primaryHeld = (event: { metaKey: boolean; ctrlKey: boolean }): boolean =>
  current === 'mac' ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey
/** A shortcut as this system writes it: `⇧⌘Z`, `Ctrl+Shift+Z`. */
export const hostChord = (key: string, shift = false): string => current === 'mac' ? `${shift ? '⇧' : ''}⌘${key}` : `Ctrl+${shift ? 'Shift+' : ''}${key}`
/** A key's name in a sentence, where the two keyboards' words differ. */
const winNames: Readonly<Record<number, string>> = { 36: 'Enter', 114: 'Insert' }
export const hostName = (macCode: number, fallback: string): string => (current === 'win' ? winNames[macCode] : undefined) ?? fallback
