// TASTE-304: bakes the controller's flat first frame (core/dualsenseFlat.png): the model at rest, seen by the keys
// scene's camera at its fitting box, each pixel the index of the colour the 平涂 body would draw there. The page paints
// it with the theme's tones (flatBodyTones) until the model's own first frame is on screen, so nothing jumps.
// Run: npm run dev, then `node scripts/bake-dualsense-flat.mjs` (it opens this page headless and writes the file).
import { Group, LineBasicMaterial, LineSegments, LinearSRGBColorSpace, Mesh, OrthographicCamera, Scene, WebGLRenderer, type Color } from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'
import { applyRoles } from '../../core/dualsenseRoles'
import { splitDualSenseIntoParts } from '../../core/dualsenseParts'
import { createStageMaterials } from '../../core/stageMaterials'
import { FLAT_FRAME, FLAT_STEP, MARK_LINEAR } from '../../core/dualsenseFlat'
import { derive, presets } from '../../theme'

const out = document.getElementById('out')!
new GLTFLoader().load('/models/DualSenseController.glb', gltf => {
  // The model as DualSenseScene places it.
  const model = new Group()
  model.add(gltf.scene)
  model.rotation.set(0, Math.PI, 0)
  model.position.y = 0.008
  model.updateMatrixWorld(true)
  const sources: import('three').BufferGeometry[] = []
  model.traverse(object => { if (object instanceof Mesh) sources.push(object.geometry) })
  applyRoles(sources)
  const split = splitDualSenseIntoParts(model)
  const halos = new Set<Mesh>()
  for (const records of split.parts.values()) for (const part of records) halos.add(part.halo)

  // The body shader with index colours in place of tones: tone i is linear red (i + 1) × FLAT_STEP / 255, the marks
  // MARK_LINEAR / 255; the renderer sRGB-encodes them (FLAT_STORED decodes).
  const materials = createStageMaterials()
  const theme = presets[0].theme
  materials.restyle({ theme, derived: derive({ ...theme, tex: 'flat' }), texture: 'flat', reduced: false, degraded: [], chain: [], drawing: 'theme' })
  ;(materials.body.flat.uniforms.tones.value as Color[]).forEach((color, i) => { color.r = (i + 1) * FLAT_STEP / 255; color.g = 0; color.b = 0 })
  const mark = new LineBasicMaterial({ toneMapped: false })
  mark.color.setRGB(MARK_LINEAR / 255, 0, 0, LinearSRGBColorSpace)
  model.traverse(object => {
    if (object instanceof LineSegments) object.material = mark
    else if (object instanceof Mesh) { if (halos.has(object)) object.visible = false; else object.material = materials.body.flat }
  })

  const scene = new Scene(); scene.add(model)
  const { width, height, world } = FLAT_FRAME
  const camera = new OrthographicCamera(-world.width / 2, world.width / 2, world.height / 2, -world.height / 2, 0.001, 10)
  camera.position.set(0, 0.034, 0.76)
  camera.lookAt(0, 0.008, 0)
  camera.updateMatrixWorld()
  const renderer = new WebGLRenderer({ antialias: false, alpha: true, preserveDrawingBuffer: true })
  renderer.setPixelRatio(1)
  renderer.setSize(width, height, false)
  renderer.setClearColor(0x000000, 0)
  renderer.render(scene, camera)
  out.textContent = renderer.domElement.toDataURL('image/png')
}, undefined, error => { out.textContent = 'ERROR ' + String(error) })
