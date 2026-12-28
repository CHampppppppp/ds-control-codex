import type { Config, KeyFact, KeyFactsReply, LayerFacts } from '../contracts'
import { parseCombo } from '../core/combos'
import { selfApp } from '../core/profiles'

/**
 * AC-COVER B2: a stand-in for native's describer of an app's keys (`Sources/DSConfig/KeyFacts.swift`), for the page's
 * tests and the browser preview, where there is no App to ask `describeKeys`. The page itself never uses it.
 * `keyFacts.fixture.json` holds what the Swift describer says for a few drafts; `keyFacts.test.ts` checks this against
 * it, so it cannot drift.
 */
type Table = Record<string, string>
/** The base slots an app's layer has (`Configuration.baseSlotIDs`); DS Control's adds the two sticks. */
export const baseSlots = ['cross', 'circle', 'square', 'triangle', 'create', 'options', 'optionsHold', 'l1', 'r1', 'l2', 'r2', 'l3', 'r3', 'home',
  'touchpad', 'touchpadHold', 'up', 'down', 'left', 'right']
const selfSlots = [...baseSlots, 'leftStick', 'rightStick']
const edges: Table = { ls: 'leftStick', rs: 'rightStick' }
/** The key a combo's input is on: a touchpad region on the touchpad, `l2Full` on L2, `lsDown` on the left stick's down. */
const keyOf = (input: string) => input.startsWith('touchpad') ? 'touchpad' : /^[lr]2Full$/.test(input) ? input.slice(0, 2)
  : /^[lr]s(Up|Down|Left|Right)$/.test(input) ? edges[input.slice(0, 2)] + input.slice(2) : input
const directions = ['Up', 'Down', 'Left', 'Right']
/** A chord's and a hold's inputs in native's order (`Bindings.ordering`), whatever order the draft spells them in. */
export const inputOrder = ['l1', 'r1', 'l2', 'r2', 'l3', 'r3', 'cross', 'circle', 'square', 'triangle', 'create', 'options', 'home', 'up', 'down', 'left', 'right', 'r3',
  ...directions.flatMap(way => [`leftStick${way}`, `rightStick${way}`]), ...directions.flatMap(way => [`ls${way}`, `rs${way}`]), 'l2Full', 'r2Full',
  'touchpad', 'touchpadLeft', 'touchpadQ1', 'touchpadQ2', 'touchpadQ3', 'touchpadQ4', 'touchpadRight']
const rank = (input: string) => { const index = inputOrder.indexOf(input); return index < 0 ? inputOrder.length : index }
/** In a hold a stick direction is the push to the edge: `leftStickDown` is `lsDown`. */
const edge = (input: string) => /^(left|right)Stick(Up|Down|Left|Right)$/.test(input) ? input.slice(0, 1) + 's' + input.replace(/^(left|right)Stick/, '') : input
/** Which key a stored path hangs on and how it is pressed. */
export function keyShape(path: string): Pick<KeyFact, 'key' | 'pattern' | 'combo'> {
  const [section, slot] = path.split(/\.(.*)/s)
  if (section === 'macro') return { key: slot, pattern: 'l1' }
  if (section === 'base') return slot.endsWith('Hold') ? { key: slot.slice(0, -4), pattern: 'hold' } : { key: slot, pattern: 'press' }
  const { gesture, inputs: spelled, seconds } = parseCombo(slot)
  const held = gesture === 'hold' ? spelled.map(edge) : spelled
  const inputs = gesture === 'chord' || gesture === 'hold' ? [...held].sort((a, b) => rank(a) - rank(b)) : held
  const last = keyOf(inputs[inputs.length - 1] ?? '')
  if (gesture === 'tap') return { key: 'touchpad', pattern: 'touch', combo: slot }
  if ((gesture === 'double' || gesture === 'hold') && inputs.length === 1 && seconds === undefined && keyOf(inputs[0]) === inputs[0])
    return { key: inputs[0], pattern: gesture }
  return { key: last, pattern: gesture, combo: slot }
}

/** `describeKeys` for the draft the page sends (without DS Control's shipped keys); `selfBase` is those keys, `shipped`
 *  Global as shipped (PF-01: Global's own keys are where the draft differs from it). */
export function describeKeys(config: Config, selfBase: Table = {}, shipped?: Config): KeyFactsReply {
  const global = config as unknown as Record<string, Table | undefined>, layers: Record<string, LayerFacts> = {}
  for (const app of new Set([...Object.keys(config.apps ?? {}), selfApp])) {
    const own = app === selfApp, layer = (config.apps?.[app] ?? {}) as Record<string, Table | undefined>
    // Where the app's Profile starts: Global, and for DS Control's base keys its shipped ones.
    const start = (section: string, slot: string) => own && section === 'base' ? selfBase[slot] ?? global.base?.[slot] : global[section]?.[slot]
    const entries: KeyFact[] = []
    for (const section of ['base', 'macro', 'triggers']) for (const [slot, action] of Object.entries(layer[section] ?? {})) {
      const before = start(section, slot), path = `${section}.${slot}`
      if (action === before) continue
      entries.push({ path, ...keyShape(path), action, ...(before && before !== 'none' ? { was: before } : {}), source: 'own' })
    }
    const inherited = (own ? selfSlots : baseSlots).flatMap((slot): KeyFact[] => {
      const action = layer.base?.[slot] ?? start('base', slot), path = `base.${slot}`
      if (action === undefined || entries.some(entry => entry.path === path)) return []
      return [{ path, ...keyShape(path), action, source: own ? 'selfDefault' : 'global', inherited: true }]
    })
    layers[app] = { entries, inherited }
  }
  if (!shipped) return { valid: true, layers }
  const factory = shipped as unknown as Record<string, Table | undefined>, entries: KeyFact[] = []
  for (const section of ['base', 'macro', 'triggers']) for (const slot of new Set([...Object.keys(global[section] ?? {}), ...Object.keys(factory[section] ?? {})])) {
    const action = global[section]?.[slot], before = factory[section]?.[slot], path = `${section}.${slot}`
    if (action === before) continue
    entries.push({ path, ...keyShape(path), action: action ?? 'none', ...(before && before !== 'none' && before !== action ? { was: before } : {}), source: 'own' })
  }
  return { valid: true, layers, global: { entries, inherited: [] } }
}
