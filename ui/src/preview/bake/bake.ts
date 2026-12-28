// TASTE-303: bakes the DualSense model's per-vertex roles (white shell, dark inner plastic, light bar) out of its
// textures, once, into `core/dualsenseRoles.json`. The app never reads the textures for this again.
// Run: npm run dev, then `node scripts/bake-dualsense-roles.mjs` (it opens this page headless and writes the file).
import { Mesh, type BufferGeometry, type MeshStandardMaterial, type Texture } from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'
import { encodeRoles, ROLE } from '../../core/dualsenseRoles'

const size = 512
const canvas = document.createElement('canvas')
canvas.width = canvas.height = size
const context = canvas.getContext('2d', { willReadFrequently: true })!
const pixelsOf = (texture: Texture | null | undefined) => {
  const image = texture?.image as CanvasImageSource | undefined
  if (!image) return null
  context.clearRect(0, 0, size, size)
  context.drawImage(image, 0, 0, size, size)
  return context.getImageData(0, 0, size, size).data
}
const sample = (pixels: Uint8ClampedArray, u: number, v: number) => {
  const x = Math.min(size - 1, Math.max(0, Math.floor((u - Math.floor(u)) * size))), y = Math.min(size - 1, Math.max(0, Math.floor((v - Math.floor(v)) * size)))
  const at = (y * size + x) * 4
  return (0.2126 * pixels[at] + 0.7152 * pixels[at + 1] + 0.0722 * pixels[at + 2]) / 255
}

new GLTFLoader().load('/models/DualSenseController.glb', gltf => {
  const meshes: { name: string; material: string; count: number; roles: string; tally: number[] }[] = []
  gltf.scene.traverse(object => {
    if (!(object instanceof Mesh)) return
    const geometry = object.geometry as BufferGeometry, material = object.material as MeshStandardMaterial
    const uv = geometry.getAttribute('uv'), count = geometry.getAttribute('position').count
    const base = pixelsOf(material.map), glow = pixelsOf(material.emissiveMap)
    const roles = new Uint8Array(count)
    for (let i = 0; i < count; i++) {
      if (!uv || !base) { roles[i] = ROLE.shell; continue }
      const u = uv.getX(i), v = uv.getY(i)
      // The light bar's emissive peaks near 0.44 in this model, so 0.2 finds it without catching texture noise.
      roles[i] = glow && sample(glow, u, v) > 0.2 ? ROLE.lightBar : sample(base, u, v) > 0.42 ? ROLE.shell : ROLE.core
    }
    const tally = [0, 0, 0]; roles.forEach(r => tally[r]++)
    meshes.push({ name: object.name, material: material.name, count, roles: encodeRoles(roles), tally })
  })
  document.getElementById('out')!.textContent = JSON.stringify(meshes)
}, undefined, error => { document.getElementById('out')!.textContent = 'ERROR ' + String(error) })
