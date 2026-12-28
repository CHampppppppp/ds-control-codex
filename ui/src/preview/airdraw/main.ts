// TASTE-305: the air-draw canvas with a few demo strokes, the pen and the laser beam, in any preset theme — for the
// seven-theme screenshots. `#theme=<preset id>` picks the theme (switching it in the app is TASTE-105). Preview only.
import { Vector3 } from 'three'
import { nativeBridge } from '../../bridge'
import { palette } from '../../blocks'
import { createLabScene } from '../../lab/scene'
import { derive, presets, setCurrentTheme, currentTheme, setDegrade } from '../../theme'

nativeBridge.setActivity(true, 1)
const paint = () => {
  const d = derive(currentTheme()), root = document.documentElement.style
  root.setProperty('--paper', d.paper); root.setProperty('--slab-fill', d.slabFill)
}
// TASTE-308: `&degrade=1` draws the scene as it falls back (Low Power Mode), for the before/after shots.
const fromHash = () => {
  const query = new URLSearchParams(location.hash.slice(1))
  setDegrade('lowPower', query.get('degrade') === '1')
  const preset = presets.find(p => p.id === query.get('theme'))
  if (preset) setCurrentTheme(preset.theme)
  paint()
}
fromHash()
window.addEventListener('hashchange', fromHash)

const scene = createLabScene(document.getElementById('host')!)!
// Three strokes: a spiral, a wave, a loop, in three swatches of the ink palette.
const draw = (color: string, at: (t: number) => Vector3, radius: (t: number) => number) => {
  const stroke = scene.begin(color)
  for (let i = 0; i <= 80; i++) stroke.add(at(i / 80), radius(i / 80))
}
draw(palette[0].value, t => new Vector3(Math.cos(t * 9) * (0.3 + t), t * 1.6 - 0.8, Math.sin(t * 9) * (0.3 + t) - 0.4), t => 0.02 + 0.03 * t)
draw(palette[1].value, t => new Vector3(t * 3 - 1.5, Math.sin(t * 12) * 0.25 + 0.9, 0.6), () => 0.035)
draw(palette[4].value, t => new Vector3(Math.cos(t * 6.3) * 0.5 + 1.2, Math.sin(t * 6.3) * 0.5 - 0.2, 0.9), t => 0.015 + 0.04 * Math.sin(t * Math.PI))
// The pen in pointer mode: the beam, the depth guide, the drop line to the floor.
const point = scene.project(new Vector3(0.12, 0.05, 0), 'pointer')
scene.pen(point, 0.03, palette[2].value, false)
