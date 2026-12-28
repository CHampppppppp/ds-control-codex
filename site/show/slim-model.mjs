// 手柄模型瘦身：只留点、法线和面，贴图全去掉（这里的颜色来自烘好的角色数据，不看贴图）。5.9 MB → 约 2 MB。
//   node slim-model.mjs <DualSenseController.glb> <pad.glb>
// 点的个数和顺序不变，applyRoles 和 splitDualSenseIntoParts 照用。模型署名见 ui/public/models/DualSenseController-LICENSE.md（CC BY 4.0）。
import { readFileSync, writeFileSync } from 'node:fs'
const [from, to] = process.argv.slice(2), file = readFileSync(from), size = file.readUInt32LE(12)
const g = JSON.parse(file.subarray(20, 20 + size)), bin = file.subarray(28 + size), chunks = [], bufferViews = [], accessors = []
let at = 0
const width = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4 }
const keep = (i, index) => {
  const a = g.accessors[i], v = g.bufferViews[a.bufferView], n = width[a.type], step = v.byteStride ?? n * 4, base = (v.byteOffset ?? 0) + (a.byteOffset ?? 0)
  const out = index ? new Uint16Array(a.count) : new Float32Array(a.count * n)
  for (let k = 0; k < a.count; k++) for (let c = 0; c < n; c++) out[k * n + c] = index ? bin.readUInt32LE(base + k * step) : bin.readFloatLE(base + k * step + c * 4)
  const data = Buffer.from(out.buffer), pad = (4 - data.length % 4) % 4
  chunks.push(data, Buffer.alloc(pad)); bufferViews.push({ buffer: 0, byteOffset: at, byteLength: data.length }); at += data.length + pad
  accessors.push({ bufferView: bufferViews.length - 1, componentType: index ? 5123 : 5126, count: a.count, type: a.type, ...(a.min && !index ? { min: a.min, max: a.max } : {}) })
  return accessors.length - 1
}
const meshes = g.meshes.map(m => ({ name: m.name, primitives: m.primitives.map(p => ({ attributes: { POSITION: keep(p.attributes.POSITION), NORMAL: keep(p.attributes.NORMAL) }, indices: keep(p.indices, true), material: 0 })) }))
const json = Buffer.from(JSON.stringify({ asset: g.asset, scene: g.scene, scenes: g.scenes, nodes: g.nodes, meshes, accessors, bufferViews, buffers: [{ byteLength: at }], materials: [{ name: 'flat' }] }))
const body = Buffer.concat([json, Buffer.alloc((4 - json.length % 4) % 4, 32)]), head = Buffer.alloc(20), mid = Buffer.alloc(8)
head.write('glTF', 0); head.writeUInt32LE(2, 4); head.writeUInt32LE(28 + body.length + at, 8); head.writeUInt32LE(body.length, 12); head.write('JSON', 16); mid.writeUInt32LE(at, 0); mid.write('BIN\0', 4)
writeFileSync(to, Buffer.concat([head, body, mid, ...chunks])); console.log(to, 28 + body.length + at)
