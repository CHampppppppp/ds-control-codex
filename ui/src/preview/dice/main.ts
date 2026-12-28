// TASTE-306: the dice table at rest with six solids of one gem, in any preset theme, for the screenshots.
// `#theme=<preset id>&gem=<gem>&box=<box>&kind=<kind>&reveal=crit&degrade=1` — preview only.
// TASTE-308: `degrade=1` draws it as it falls back; `window.__toss()` throws the dice and runs them to rest (to measure).
import { Quaternion, Vector3 } from 'three'
import { nativeBridge } from '../../bridge'
import { gemLooks, type Box, type Gem } from '../../lab/dice/materials'
import { DiceWorld } from '../../lab/dice/physics'
import { type Kind } from '../../lab/dice/shapes'
import { createDiceView } from '../../lab/dice/view'
import { applyTheme, presets, setCurrentTheme, setDegrade } from '../../theme'

nativeBridge.setActivity(true, 1)
const query = new URLSearchParams(location.hash.slice(1))
setDegrade('lowPower', query.get('degrade') === '1')
const preset = presets.find(p => p.id === query.get('theme')) ?? presets[0]
setCurrentTheme(preset.theme); applyTheme(preset.theme)
const gem = (query.get('gem') ?? 'ruby') as Gem, kind = (query.get('kind') ?? 'd20') as Kind
if (!(gem in gemLooks)) throw new Error('no such gem')

const view = createDiceView(document.getElementById('host')!)!
const world = new DiceWorld(kind, 6)
view.show(world.bodies.map(body => body.shape), gem)
view.box((query.get('box') ?? 'glass') as Box)
// Six solids laid out on the floor, each turned a little differently, resting on the floor.
const bodies = world.bodies.map((body, i) => ({ ...body, p: new Vector3((i % 3 - 1) * 0.038, (Math.floor(i / 3) - 0.5) * 0.04, body.shape.radius * 0.8), q: new Quaternion().setFromAxisAngle(new Vector3(1, 0.6 * i, 0.3).normalize(), i * 0.9) }))
view.sync(bodies, world.box, 0, null)
if (query.get('reveal')) view.reveal(bodies, query.get('reveal') === 'crit' ? 'crit' : null)

declare global { interface Window { __toss?: () => Promise<void> } }
window.__toss = () => new Promise(done => {
  world.toss()
  let last = performance.now(), spent = 0
  const step = (now: number) => {
    const dt = Math.min(0.05, (now - last) / 1000); last = now; spent += dt
    world.advance(dt)
    view.sync(world.bodies, world.box, world.stir, null)
    if (world.settled || spent > 4) done(); else requestAnimationFrame(step)
  }
  requestAnimationFrame(step)
})
