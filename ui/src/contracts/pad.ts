// CFG-CORE · 界面模式 TSK-PAD-NATIVE: the controller drives the interface (PADUI-DESIGN spec §7). Swift does the ✕ / ○ swap, the L1 / R1
// hold test, repeats and stick thresholds; the page only sees logical keys. Subscribe with `BridgeClient.onPad`.
/** `aida`: AIDA's window has the keyboard. The page gets ✕ ○, the directions, Options and the scroll; every other key goes on
 *  doing what the user gave it (typing, deleting, voice input), so there are no tab keys and no △. */
export type PadSurface = 'window' | 'memoPanel' | 'aida'
export type PadKey = 'up' | 'down' | 'left' | 'right' | 'confirm' | 'back' | 'primary' | 'options' | 'prevTab' | 'nextTab' | 'prevSection' | 'nextSection' | 'home'
export const padKeys: readonly PadKey[] = ['up', 'down', 'left', 'right', 'confirm', 'back', 'primary', 'options', 'prevTab', 'nextTab', 'prevSection', 'nextSection', 'home']
/** A button a page takes for itself while it is up (`usePadButton`): the keys page's □ switches its layer. */
export type PadClaim = 'square'
export const padClaims: readonly PadClaim[] = ['square']
/** M2: what R2 feels like now. 'drawer': resistance, and only a full pull opens the head the focus is on (a list). */
export type PadTriggerFeel = 'drawer' | 'none'
/** §7.1 Swift → page. `padMode`: the window came to the front / left it, the panel began / ended tidying up. */
export type PadEvent =
  | { version: 1; type: 'padMode'; payload: { active: boolean; surface: PadSurface; swapConfirm: boolean } }
  | { version: 1; type: 'pad'; payload: { key: PadKey; repeat: boolean } }
  | { version: 1; type: 'padScroll'; payload: { dx: number; dy: number } }   // pixels, at most one per frame
  | { version: 1; type: 'padButton'; payload: { button: PadClaim } }   // a claimed button, once per press
export type PadCue = 'select' | 'wall' | 'activate' | 'open' | 'close' | 'detent' | 'edge' | 'focus' | 'deny'
  // TASTE-406: the interface's motions, each as long as its motion (table: `pad/cues.ts`).
  | 'page' | 'section' | 'drawer-in' | 'drawer-out' | 'moment'
  // REMIND-WHEEL: one step of a scroll or a time wheel (one sharp pulse).
  | 'ratchet'
  // TASTE-606: 工坊 › 主题's dice rolled a theme (a short rattle and a landing).
  | 'theme-roll'
/** 'native': a practice area — the controller gets its ordinary mappings until another kind. */
/** 'edit' (UNIFY): a field is being edited — ordinary mappings, but confirm / back still come as `pad` keys. */
export type PadFocusKind = 'select' | 'number' | 'text' | 'other' | 'native' | 'edit'
/** §7.2 page → Swift, through `request(type, payload)`. In the memo panel's page the same three go through its
 *  `memoEditor` handler as `{ type, payload }`, after it posts `{ type: 'padReady', ready: true }`. */
export interface PadRequests {
  padCue: { cue: PadCue; pan: number }   // pan -1…1
  padFocus: { kind: PadFocusKind }       // 'select': R2 pulls like a bow
  padText: { action: 'begin' | 'end' }   // voice input on a text field
  padReady: { ready: boolean }           // main window: this page handles the pad events; until then no interface mode
  padClaim: { buttons: PadClaim[] }      // these come as padButton, not as their ordinary mappings; [] gives them back
  padTrigger: { r2: PadTriggerFeel }     // M2: the focus is on a head R2 opens ('drawer') or not ('none')
}
