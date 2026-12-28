// 远处的手柄：把整只手柄的点按小格子并在一起，11 万个面减到几千个，留着角色（白壳、黑芯、灯条）。成群出现的时候用它。
//   node lite-pad.mjs <three 所在的 node_modules>
import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { registerHooks } from 'node:module'
const here = dirname(fileURLToPath(import.meta.url)), modules = resolve(process.argv[2] ?? join(here, '../../ui/node_modules'))
registerHooks({ resolve: (name, context, next) => name === 'three' ? { url: pathToFileURL(join(modules, 'three/build/three.module.js')).href, shortCircuit: true } : name.startsWith('three/addons/') ? { url: pathToFileURL(join(modules, 'three/examples/jsm', name.slice(13))).href, shortCircuit: true } : next(name, context) })
const THREE = await import('three'), { GLTFLoader } = await import('three/addons/loaders/GLTFLoader.js'), { applyRoles } = await import('./dualsense-parts.js')
const file = readFileSync(join(here, 'pad.glb')), gltf = await new GLTFLoader().parseAsync(file.buffer.slice(file.byteOffset, file.byteOffset + file.length), ''), meshes = []
gltf.scene.updateMatrixWorld(true); gltf.scene.traverse(o => { if (o.isMesh) meshes.push(o) }); applyRoles(meshes.map(m => m.geometry))
const box = new THREE.Box3().setFromObject(gltf.scene), size = box.getSize(new THREE.Vector3()), mid = box.getCenter(new THREE.Vector3()), GRID = 1 / 36, cells = new Map(), faces = [], v = new THREE.Vector3(), n = new THREE.Vector3()
for (const m of meshes) {
  const p = m.geometry.getAttribute('position'), q = m.geometry.getAttribute('normal'), role = m.geometry.getAttribute('dsRole'), index = m.geometry.index.array, turn = new THREE.Matrix3().getNormalMatrix(m.matrixWorld)
  const cell = i => { v.fromBufferAttribute(p, i).applyMatrix4(m.matrixWorld).sub(mid).divideScalar(size.x); v.x *= -1; v.z *= -1; n.fromBufferAttribute(q, i).applyMatrix3(turn).normalize(); n.x *= -1; n.z *= -1 // 和 pad.js 一样，转过来朝着镜头
    const r = role ? Math.round(role.getX(i)) : 1, key = [r, n.z > 0 ? 1 : 0, ...v.toArray().map(c => Math.round(c / GRID))].join(); let c = cells.get(key); if (!c) cells.set(key, c = { id: cells.size, r, p: [0, 0, 0], n: [0, 0, 0], k: 0 })
    v.toArray().forEach((x, j) => { c.p[j] += x }); n.toArray().forEach((x, j) => { c.n[j] += x }); c.k++; return c }
  for (let i = 0; i < index.length; i += 3) faces.push([cell(index[i]), cell(index[i + 1]), cell(index[i + 2])])
}
const seen = new Set(), keep = faces.filter(([a, b, c]) => { if (a === b || b === c || a === c) return false; const key = [a.id, b.id, c.id].sort((x, y) => x - y).join(); if (seen.has(key)) return false; seen.add(key); return true })
const list = [...cells.values()], out = Buffer.alloc(8 + list.length * 12 + keep.length * 6); out.writeUInt32LE(list.length, 0); out.writeUInt32LE(keep.length, 4)
list.forEach((c, i) => { const at = 8 + i * 12, l = Math.hypot(...c.n) || 1; c.p.forEach((x, j) => out.writeInt16LE(Math.round(x / c.k * 32000), at + j * 2)); c.n.forEach((x, j) => out.writeInt8(Math.round(x / l * 127), at + 6 + j)); out.writeUInt8(c.r, at + 9) })
keep.forEach((f, i) => f.forEach((c, j) => out.writeUInt16LE(c.id, 8 + list.length * 12 + i * 6 + j * 2)))
writeFileSync(join(here, 'pad-lite.bin'), out); console.log('点', list.length, '面', keep.length, '字节', out.length)
