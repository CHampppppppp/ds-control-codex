// TASTE-001 立体样稿。真的手柄模型按 design.md §3.10 的三种画法（平涂 / 全息 / 辉光）画在斜板上；
// 七套主题、形、斜度、三种状态、宝石骰子都能切。只在预览里（npm run dev → /src/preview/taste3d/index.html），不进正式包。
// 地址可以带参数，方便截图：#theme=光网&tex=glow&angle=16&state=all&gem=ruby
// 规矩（§3.10）：画布透明，底下是板；换主题和拖斜度只改材质参数和板的形状，场景不重建；不动就不画；窗口看不见时不画。
// TASTE-302 起这里用正式的舞台（core/stage.ts）、材质工厂（core/stageMaterials.ts）和主题模型（theme/），不再自己抄一份。
import {
  BufferGeometry, EdgesGeometry, Float32BufferAttribute, Group, LineBasicMaterial, Mesh, OrthographicCamera, Raycaster, Vector2, Vector3,
  type Material, type ShaderMaterial,
} from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'
import { LineSegments2 } from 'three/examples/jsm/lines/LineSegments2.js'
import { LineSegmentsGeometry } from 'three/examples/jsm/lines/LineSegmentsGeometry.js'
import type { ControllerInputId } from '../../contracts'
import { splitDualSenseIntoParts } from '../../core/dualsenseParts'
import { createStage } from '../../core/stage'
import { createStageMaterials, DEPTH_LAYER, type Role } from '../../core/stageMaterials'
import { t, type TextKey } from '../../i18n'
import { gemLooks, gems, type Gem } from '../../lab/dice/materials'
import { shapeOf } from '../../lab/dice/shapes'
import { presets, setCurrentTheme, type Shape, type Texture, type Theme } from '../../theme'
import './style.css'

// ── 样稿里的字（预览目录不走字典；正式做时这些进 locales）──
const shapeNames: Record<Shape, string> = { para: '平行四边形' }
const texNames: Record<Texture, string> = { flat: '平涂', holo: '全息', glow: '辉光' }
const gemNames: Record<Gem, string> = { ruby: '红宝石', sapphire: '蓝宝石', emerald: '祖母绿', spessartine: '锰铝榴石', pinkDiamond: '粉钻', whiteDiamond: '白钻', obsidian: '黑曜石', metal: '金属' }
const stateNames = { select: '选中', press: '按下', conflict: '冲突' } as const
type Demo = keyof typeof stateNames
/** 演示用的键：选中 △（点别的键可以换），按下 ✕，冲突 □。肩键从正面几乎看不见，所以冲突放在正面的键上。 */
const CONFLICT: ControllerInputId = 'buttonX'
const partNames: Partial<Record<ControllerInputId, string>> = {
  buttonA: '✕', buttonB: '○', buttonX: '□', buttonY: '△', leftShoulder: 'L1', rightShoulder: 'R1', leftTrigger: 'L2', rightTrigger: 'R2',
  dpadUp: '十字键上', dpadDown: '十字键下', dpadLeft: '十字键左', dpadRight: '十字键右', leftStickClick: '左摇杆', rightStickClick: '右摇杆',
  touchpad: '触控板', menu: '选项', view: '分享', home: 'PS', share: '静音',
}
const words = {
  theme: '主题', tex: '质感', shape: '形', angle: '斜度', state: '状态', gem: '宝石', spin: '持续转动', perf: '读数',
  fps: '帧/秒', ms: '毫秒/帧', frames: '已画帧', calls: '绘制', tris: '三角形', loading: '正在读手柄模型…', failed: '手柄模型没读到',
  reduced: '系统开了「减弱动态效果」：全息和辉光退回平涂', demoKey: '演示键', bound: '确认',
}

// ── 舞台：固定 1180×684（样稿的页面区），整体按窗口缩放，和 mock.html 一样 ──
const W = 1180, H = 684
const CENTER = { x: 590, y: 290 }                // 手柄中心（样稿键位页的图的中心）
const SLAB = { l: 290, r: 890, at: 290 }         // 键位页的板：两条边绕手柄中心转
const DIE = { x: 1010, y: 440, r: 64 }
const PX = 0.4 / 500                               // 世界单位 / 像素：手柄宽 0.40，画 500 像素宽

const $ = <T extends Element>(selector: string) => document.querySelector(selector) as T
const stage = $<HTMLDivElement>('#stage')
const slabSvg = $<SVGSVGElement>('#slab')
const flatSvg = $<SVGSVGElement>('#flat')
const host = $<HTMLDivElement>('#gl')

/** 七套预制主题，按界面上的名字（晴空、夜航……）取，地址参数也用这个名字。 */
const themes: Record<string, Theme> = Object.fromEntries(presets.map(p => [t(p.name as TextKey), p.theme]))
const firstTheme = Object.keys(themes)[0]
const state = {
  theme: firstTheme as string | null, ...structuredClone(themes[firstTheme]),
  demo: { select: true, press: false, conflict: false } as Record<Demo, boolean>,
  picked: null as ControllerInputId | null,
  gem: 'ruby' as Gem, spin: false,
}
const currentTheme = (): Theme => ({ shape: state.shape, angle: state.angle, tex: state.tex, colors: state.colors })
setCurrentTheme(currentTheme())

// ── 舞台：透明渲染器、读当前主题、按需排帧、看不见时停（core/stage.ts）──
const camera = new OrthographicCamera(-CENTER.x * PX, (W - CENTER.x) * PX, CENTER.y * PX, -(H - CENTER.y) * PX, 0.01, 10)
camera.position.set(0, 0, 2)
const materials = createStageMaterials()
let ready = false
const stats = { frames: 0, renderMs: 0, recent: [] as number[] }
const st = createStage({
  kind: 'preview',
  host, camera,
  restyle: look => { materials.restyle(look); if (ready) paint() },
  frame: now => animate(now),
  draw: (renderer, scene, cam, look) => {
    const start = performance.now()
    materials.draw(renderer, scene, cam, look)
    stats.renderMs = stats.renderMs * 0.9 + (performance.now() - start) * 0.1
    stats.frames++
  },
})!
const renderer = st.renderer, scene = st.scene
materials.setResolution(W * renderer.getPixelRatio(), H * renderer.getPixelRatio())
const requestRender = () => st.requestRender()

/** 手柄：viewRoot 管人抓着转；它下面是模型。平影是另一棵树，跟着转、被压扁、往右下错开。 */
const viewRoot = new Group(); viewRoot.rotation.order = 'YXZ'; scene.add(viewRoot)
const shadowRoot = new Group(); shadowRoot.position.set(0.012, -0.016, -0.3); shadowRoot.scale.set(1, 1, 0.02); scene.add(shadowRoot)
const shadowSpin = new Group(); shadowSpin.rotation.order = 'YXZ'; shadowRoot.add(shadowSpin)

interface Piece {
  mesh: Mesh
  /** 白壳、深色件，或者一块网格里两样都有（按贴图切成两组，材质给数组）。 */
  kind: 'shell' | 'core' | 'split'
  input?: ControllerInputId
  edges: LineSegments2[]
  hull: Mesh<BufferGeometry, ShaderMaterial>
  rest?: Vector3
  symbol?: LineBasicMaterial
}
const pieces: Piece[] = []
const byInput = new Map<ControllerInputId, Piece[]>()

/**
 * 模型的黑白是画在贴图上的（一块网格里既有白壳也有黑面板），三种画法都不用贴图，所以先按贴图把每个三角形认成白或黑：
 * 取三角形重心处的底色亮度。一块网格全白或全黑就整块算一种；两样都有就把索引排成两组。
 */
const probe = document.createElement('canvas')
function classify(mesh: Mesh): Piece['kind'] {
  const source = Array.isArray(mesh.material) ? mesh.material[0] : mesh.material
  const image = (source as Material & { map?: { image?: CanvasImageSource & { width: number; height: number } } | null }).map?.image
  const geometry = mesh.geometry as BufferGeometry, uv = geometry.getAttribute('uv'), index = geometry.getIndex()
  const tint = (source as Material & { color?: { getHSL(target: { h: number; s: number; l: number }): unknown } }).color
  if (!image || !uv) { const hsl = { h: 0, s: 0, l: 1 }; tint?.getHSL(hsl); return hsl.l > 0.42 ? 'shell' : 'core' }
  const size = 256
  probe.width = probe.height = size
  const context = probe.getContext('2d', { willReadFrequently: true })!
  context.drawImage(image, 0, 0, size, size)
  const pixels = context.getImageData(0, 0, size, size).data
  const count = index ? index.count / 3 : uv.count / 3
  const vertex = (t: number, k: number) => index ? index.getX(t * 3 + k) : t * 3 + k
  const white: number[] = [], black: number[] = []
  for (let t = 0; t < count; t++) {
    let u = 0, v = 0
    for (let k = 0; k < 3; k++) { u += uv.getX(vertex(t, k)) / 3; v += uv.getY(vertex(t, k)) / 3 }
    const x = Math.min(size - 1, Math.max(0, Math.floor((u - Math.floor(u)) * size))), y = Math.min(size - 1, Math.max(0, Math.floor((v - Math.floor(v)) * size)))
    const at = (y * size + x) * 4, light = (0.2126 * pixels[at] + 0.7152 * pixels[at + 1] + 0.0722 * pixels[at + 2]) / 255
    ;(light > 0.42 ? white : black).push(vertex(t, 0), vertex(t, 1), vertex(t, 2))
  }
  if (black.length < count * 0.04 * 3) return 'shell'
  if (white.length < count * 0.04 * 3) return 'core'
  geometry.setIndex([...white, ...black])
  geometry.clearGroups(); geometry.addGroup(0, white.length, 0); geometry.addGroup(white.length, black.length, 1)
  return 'split'
}

/** 一块网格的三层辉光棱线（实线 + 两层光晕），挂在网格底下，跟着按下一起动。 */
function edgesOf(geometry: BufferGeometry, threshold: number): LineSegments2[] {
  const edges = new EdgesGeometry(geometry, threshold)
  const lines = new LineSegmentsGeometry().fromEdgesGeometry(edges)
  edges.dispose()
  return [0, 1, 2].map(i => { const line = new LineSegments2(lines, materials.role.shell.edge[i]); line.renderOrder = 20 - i; line.visible = false; return line })
}

function adopt(mesh: Mesh, input?: ControllerInputId, rest?: Vector3, symbol?: LineBasicMaterial) {
  const kind = classify(mesh)
  const hull = new Mesh(mesh.geometry as BufferGeometry, materials.shadow); hull.visible = false
  const edges = edgesOf(mesh.geometry as BufferGeometry, 28)
  mesh.add(hull, ...edges)
  mesh.layers.enable(DEPTH_LAYER)
  const piece: Piece = { mesh, kind, input, edges, hull, rest, symbol }
  pieces.push(piece)
  if (input) byInput.set(input, [...(byInput.get(input) ?? []), piece])
  // 平影：同一份几何，另一种材质，按静止姿势摆好。
  const ghost = new Mesh(mesh.geometry, materials.shadow)
  ghost.matrixAutoUpdate = false
  ghost.matrix.copy(mesh.matrixWorld)
  shadowSpin.add(ghost)
}

const status = $<HTMLDivElement>('#status')
status.textContent = words.loading
new GLTFLoader().load('/models/DualSenseController.glb', gltf => {
  const model = new Group()
  model.add(gltf.scene)
  model.rotation.set(0, Math.PI, 0)
  model.updateMatrixWorld(true)
  const split = splitDualSenseIntoParts(model)
  // 模型本来就是米为单位、中心在原点附近（DualSenseScene 也是这样摆的），不另外缩放。
  model.updateMatrixWorld(true)
  const partMeshes = new Set<Mesh>(split.raycastMeshes)
  // 先收齐其余的网格（壳和不能按的件），再给按键挂描边和棱线，免得把刚挂上的也收进来。
  const rest: Mesh[] = []
  model.traverse(object => { if (object instanceof Mesh && !partMeshes.has(object) && !object.name.startsWith('dualsense-glow')) rest.push(object) })
  for (const [input, records] of split.parts) for (const record of records) {
    record.halo.visible = false
    adopt(record.mesh, input, record.restPosition.clone(), record.symbolMaterial)
  }
  for (const mesh of rest) adopt(mesh)
  viewRoot.add(model)
  ;(window as unknown as { taste3dScene: unknown }).taste3dScene = { scene, pieces }
  status.textContent = ''
  paint(); requestRender()
}, undefined, () => { status.textContent = words.failed })

// ── 宝石骰子：d20，平面法线；三种画法和手柄共用，只是颜色来自宝石（自带色）──
const dieRoot = new Group()
dieRoot.position.set((DIE.x - CENTER.x) * PX, -(DIE.y - CENTER.y) * PX, 0)
dieRoot.rotation.set(0.5, 0.65, 0.18)
scene.add(dieRoot)
const dieShape = shapeOf('d20')
const dieGeometry = (() => {
  const positions: number[] = [], normals: number[] = []
  const scale = DIE.r * PX / dieShape.radius
  dieShape.faces.forEach((face, f) => {
    const n = dieShape.normals[f]
    for (let i = 1; i + 1 < face.length; i++) for (const v of [face[0], face[i], face[i + 1]]) {
      const p = dieShape.vertices[v]; positions.push(p.x * scale, p.y * scale, p.z * scale); normals.push(n.x, n.y, n.z)
    }
  })
  return new BufferGeometry().setAttribute('position', new Float32BufferAttribute(positions, 3)).setAttribute('normal', new Float32BufferAttribute(normals, 3))
})()
const gemHex = (gem: Gem) => { const c = gemLooks[gem].body.color; return '#' + (typeof c === 'number' ? c.toString(16).padStart(6, '0') : '808080') }
const gemLook = materials.own(gemHex(state.gem), gemLooks[state.gem].edge)
const die = new Mesh(dieGeometry, materials.ownMaterial(gemLook))
die.layers.enable(DEPTH_LAYER)
const dieHull = new Mesh(dieGeometry, materials.shadow); dieHull.visible = false
const dieEdges = edgesOf(dieGeometry, 10).map((line, i) => { line.material = gemLook.edge[i]; return line })
die.add(dieHull, ...dieEdges)
dieRoot.add(die)
const dieShadow = new Mesh(dieGeometry, materials.paperShadow)
const dieShadowRoot = new Group(); dieShadowRoot.position.set(dieRoot.position.x + 0.012, dieRoot.position.y - 0.016, -0.3); dieShadowRoot.scale.set(1, 1, 0.02)
dieShadowRoot.add(dieShadow); dieShadow.rotation.copy(dieRoot.rotation); scene.add(dieShadowRoot)

// ── 换装：按当前质感和每块的角色给材质。只换引用、只改 uniform，不新建 ──
function roleOf(piece: Piece): Role {
  const input = piece.input, own: Role = piece.kind === 'core' ? 'core' : 'shell'
  if (!input) return own
  if (state.demo.conflict && input === CONFLICT) return 'alert'
  if ((state.demo.select && input === (state.picked ?? 'buttonY')) || (state.demo.press && input === 'buttonA')) return 'light'
  return own
}
/** 主题、质感、形、斜度变了：交给当前主题，舞台会调 restyle（材质工厂改参数）再调 paint。 */
function restyle() {
  setCurrentTheme(currentTheme())
  paint()
  requestRender()
}
/** 按每块的角色挂上材质工厂发的材质；护栏（光≈线、光≈警、警≈字）在 materialFor / hullFor 里。 */
function paint() {
  const tex = materials.texture, c = materials.colors, d = st.look.derived
  gemLook.set(gemHex(state.gem), gemLooks[state.gem].edge)
  for (const piece of pieces) {
    const role = roleOf(piece), neutral = role === 'shell' || role === 'core'
    piece.mesh.material = piece.kind === 'split' && neutral ? [materials.materialFor('shell'), materials.materialFor('core')] : materials.materialFor(role)
    const hull = materials.hullFor(role, piece.kind === 'core' ? 'core' : 'shell')
    piece.hull.visible = hull !== null
    if (hull) piece.hull.material = hull
    piece.edges.forEach((line, i) => { line.material = materials.edgeFor(role)[i]; line.visible = tex === 'glow' })
    const solid = tex === 'flat' || (role === 'light' && c.fillLight) || (role === 'alert' && (c.stripeAlert || c.alertLine !== null))
    if (piece.symbol) piece.symbol.color.set(solid ? (role === 'light' ? d.onAcid : role === 'alert' ? d.onAlert : c.mark) : role === 'light' ? c.acid : role === 'alert' ? c.alert : c.line)
  }
  die.material = materials.ownMaterial(gemLook)
  const dieOutline = materials.hullFor('shell', 'shell')
  dieHull.visible = dieOutline !== null
  if (dieOutline) dieHull.material = dieOutline
  dieEdges.forEach(line => { line.visible = tex === 'glow' })
  shadowRoot.visible = dieShadowRoot.visible = tex === 'flat'
  const root = document.documentElement.style
  for (const [name, value] of Object.entries({ paper: d.paper, ink: d.ink, slab: d.slab, 'slab-fill': d.slabFill, wire: d.wire, acid: d.acid, alert: d.alert, 'on-acid': d.onAcid, 'on-alert': d.onAlert })) root.setProperty('--' + name, value)
  stage.dataset.tex = tex
  drawSlab()
  drawCallout()
  syncPanel()
}

// ── 板：SVG，在画布底下；形和斜度只改这几个点 ──
function drawSlab() {
  const k = st.look.derived.lean, edge = (side: 'l' | 'r', y: number) => SLAB[side] + k[side] * (SLAB.at - y)
  const points = [edge('l', 0), 0, edge('r', 0), 0, edge('r', H), H, edge('l', H), H].map(v => v.toFixed(1)).join(' ')
  for (const id of ['slab-fill', 'slab-scan', 'slab-line']) slabSvg.querySelector('#' + id)!.setAttribute('points', points)
}

// ── 指向线和标签：平面层（§3.10 第 6 条）。线的一端是部位投到屏幕上的位置 ──
const project = new Vector3()
function drawCallout() {
  const input = state.demo.select ? state.picked ?? 'buttonY' : state.demo.press ? 'buttonA' : state.demo.conflict ? CONFLICT : null
  const group = flatSvg.querySelector('#callout') as SVGGElement
  const piece = input ? byInput.get(input)?.[0] : undefined
  if (!ready) return
  const label = $<HTMLDivElement>('#label')
  if (!input || !piece) { group.style.display = 'none'; label.style.display = 'none'; return }
  label.style.display = ''
  piece.mesh.updateWorldMatrix(true, false)
  piece.mesh.geometry.computeBoundingSphere()
  project.copy(piece.mesh.geometry.boundingSphere!.center).applyMatrix4(piece.mesh.matrixWorld).project(camera)
  const x = (project.x + 1) / 2 * W, y = (1 - project.y) / 2 * H
  const conflict = input === CONFLICT && state.demo.conflict && !(state.demo.select && state.picked === CONFLICT)
  const k = st.look.derived.lean, right = SLAB.r + k.r * (SLAB.at - 150) + 40
  group.style.display = ''
  group.dataset.tone = conflict ? 'alert' : 'acid'
  group.querySelector('line')!.setAttribute('x1', x.toFixed(1)); group.querySelector('line')!.setAttribute('y1', y.toFixed(1))
  group.querySelector('line')!.setAttribute('x2', String(right)); group.querySelector('line')!.setAttribute('y2', '150')
  group.querySelector('circle')!.setAttribute('cx', x.toFixed(1)); group.querySelector('circle')!.setAttribute('cy', y.toFixed(1))
  label.style.left = right + 'px'; label.style.top = '129px'
  label.dataset.tone = group.dataset.tone
  label.innerHTML = `<b>${partNames[input] ?? input}</b><span>${conflict ? stateNames.conflict : state.demo.press && input === 'buttonA' ? stateNames.press : words.bound}</span>`
}

// ── 抓着转，松手回原位；持续转动只为量帧率 ──
const view = { yaw: 0, pitch: 0, tYaw: 0, tPitch: 0 }
let drag: { x: number; y: number; yaw: number; pitch: number; moved: boolean } | null = null
const scale = () => stage.getBoundingClientRect().width / W
const raycaster = new Raycaster(); raycaster.layers.set(DEPTH_LAYER)
const pointer = new Vector2()
renderer.domElement.addEventListener('pointerdown', event => {
  drag = { x: event.clientX, y: event.clientY, yaw: view.tYaw, pitch: view.tPitch, moved: false }
  renderer.domElement.setPointerCapture(event.pointerId)
})
renderer.domElement.addEventListener('pointermove', event => {
  if (!drag) return
  const dx = (event.clientX - drag.x) / scale(), dy = (event.clientY - drag.y) / scale()
  if (Math.hypot(dx, dy) > 4) drag.moved = true
  view.tYaw = Math.max(-1.1, Math.min(1.1, drag.yaw + dx * 0.008))
  view.tPitch = Math.max(-0.7, Math.min(0.7, drag.pitch + dy * 0.008))
  requestRender()
})
renderer.domElement.addEventListener('pointerup', event => {
  if (drag && !drag.moved) {
    const bounds = renderer.domElement.getBoundingClientRect()
    pointer.set((event.clientX - bounds.left) / bounds.width * 2 - 1, -((event.clientY - bounds.top) / bounds.height) * 2 + 1)
    raycaster.setFromCamera(pointer, camera)
    const hit = raycaster.intersectObjects(pieces.filter(p => p.input).map(p => p.mesh), false)[0]
    const input = hit?.object ? pieces.find(p => p.mesh === hit.object)?.input : undefined
    if (input) { state.picked = input; state.demo.select = true; restyle() }
  }
  drag = null
  view.tYaw = 0; view.tPitch = 0
  requestRender()
})

// ── 每帧：有东西在动就返回 true，舞台接着排下一帧 ──
let spinT = 0
const approach = (from: number, to: number, k = 0.2) => Math.abs(to - from) < 1e-4 ? to : from + (to - from) * k
function animate(now: number): boolean {
  stats.recent.push(now)
  if (!ready) return false
  let moving = false
  if (state.spin) { spinT += 1 / 60; view.tYaw = Math.sin(spinT * 0.9) * 0.6; view.tPitch = Math.sin(spinT * 0.5) * 0.2; moving = true }
  const yaw = approach(view.yaw, view.tYaw), pitch = approach(view.pitch, view.tPitch)
  if (yaw !== view.yaw || pitch !== view.pitch) moving = true
  view.yaw = yaw; view.pitch = pitch
  viewRoot.rotation.set(pitch, yaw, 0); shadowSpin.rotation.copy(viewRoot.rotation)
  for (const [input, list] of byInput) for (const piece of list) {
    if (!piece.rest) continue
    const z = piece.rest.z - (state.demo.press && input === 'buttonA' ? 0.02 : 0)
    const next = approach(piece.mesh.position.z, z, 0.4)
    if (next !== piece.mesh.position.z) { piece.mesh.position.z = next; moving = true }
  }
  if (moving) drawCallout()
  return moving
}

// ── 调参台 ──
function chips(root: HTMLElement, items: Record<string, string>, pick: (id: string) => void) {
  root.innerHTML = Object.entries(items).map(([id, label]) => `<button data-id="${id}">${label}</button>`).join('')
  root.addEventListener('click', event => { const id = (event.target as HTMLElement).closest('button')?.dataset.id; if (id) pick(id) })
}
const setTheme = (id: string) => { Object.assign(state, { theme: id }, structuredClone(themes[id])); restyle() }
chips($('#p-theme'), Object.fromEntries(Object.entries(themes).map(([id, t]) => [id, `<i style="background:${t.colors.slab}"></i><i style="background:${t.colors.acid}"></i>${id}`])), setTheme)
chips($('#p-tex'), texNames, id => { state.tex = id as Texture; restyle() })
chips($('#p-shape'), shapeNames, id => { state.shape = id as Shape; restyle() })
chips($('#p-state'), stateNames, id => { state.demo[id as Demo] = !state.demo[id as Demo]; paint(); requestRender() })
chips($('#p-gem'), Object.fromEntries(gems.map(g => [g, `<i style="background:${gemHex(g)}"></i>${gemNames[g]}`])), id => { state.gem = id as Gem; paint(); requestRender() })
chips($('#p-spin'), { spin: words.spin }, () => { state.spin = !state.spin; syncPanel(); requestRender() })
const angleInput = $<HTMLInputElement>('#p-angle')
angleInput.addEventListener('input', () => { state.angle = Number(angleInput.value); restyle() })
for (const [id, text] of Object.entries({ 'l-theme': words.theme, 'l-tex': words.tex, 'l-shape': words.shape, 'l-angle': words.angle, 'l-state': words.state, 'l-gem': words.gem, 'l-perf': words.perf })) $(`#${id}`).textContent = text
function syncPanel() {
  const mark = (selector: string, on: (id: string) => boolean) => document.querySelectorAll<HTMLButtonElement>(`${selector} button`).forEach(b => b.setAttribute('aria-pressed', String(on(b.dataset.id!))))
  mark('#p-theme', id => id === state.theme); mark('#p-tex', id => id === state.tex); mark('#p-shape', id => id === state.shape)
  mark('#p-state', id => state.demo[id as Demo]); mark('#p-gem', id => id === state.gem); mark('#p-spin', () => state.spin)
  angleInput.value = String(state.angle)
  $('#v-angle').textContent = `${state.angle > 0 ? '+' : ''}${state.angle}°`
  $('#reduced').textContent = st.look.reduced ? words.reduced : ''
}
// 读数：每秒更新一次文字（不触发 WebGL 帧）。帧/秒 = 最近一秒里真正画了几帧；待机时应该是 0。
setInterval(() => {
  const now = performance.now()
  stats.recent = stats.recent.filter(t => now - t < 1000)
  const info = renderer.info.render
  $('#perf').textContent = `${stats.recent.length} ${words.fps} · ${stats.renderMs.toFixed(2)} ${words.ms} · ${stats.frames} ${words.frames} · ${info.calls} ${words.calls} · ${info.triangles} ${words.tris}`
  ;(window as unknown as { taste3d: unknown }).taste3d = { fps: stats.recent.length, renderMs: stats.renderMs, frames: stats.frames, calls: info.calls, triangles: info.triangles }
}, 1000)

// ── 缩放舞台到窗口 ──
function fit() {
  const panel = $<HTMLElement>('#panel').getBoundingClientRect().height
  const k = Math.min(window.innerWidth / W, (window.innerHeight - panel) / H)
  stage.style.transform = `scale(${k})`
  stage.style.left = `${(window.innerWidth - W * k) / 2}px`
  stage.style.top = `${Math.max(0, (window.innerHeight - panel - H * k) / 2)}px`
}
window.addEventListener('resize', fit)

// ── 地址参数（改了地址也跟着变，方便截图）──
function fromHash() {
  const params = new URLSearchParams(decodeURIComponent(location.hash.slice(1)))
  const wantTheme = params.get('theme'); if (wantTheme && themes[wantTheme]) Object.assign(state, { theme: wantTheme }, structuredClone(themes[wantTheme]))
  const wantTex = params.get('tex'); if (wantTex && wantTex in texNames) state.tex = wantTex as Texture
  const wantShape = params.get('shape'); if (wantShape && wantShape in shapeNames) state.shape = wantShape as Shape
  const wantAngle = params.get('angle'); if (wantAngle !== null) state.angle = Math.max(-20, Math.min(20, Number(wantAngle)))
  const wantState = params.get('state'); if (wantState !== null) for (const key of Object.keys(stateNames) as Demo[]) state.demo[key] = wantState === 'all' || wantState.split(',').includes(key)
  const wantGem = params.get('gem'); if (wantGem && (gems as readonly string[]).includes(wantGem)) state.gem = wantGem as Gem
  state.spin = params.get('spin') === '1'
  // 只为截图：把镜头停在一个转过的姿势（人抓着转、松手就回原位）。
  view.tYaw = view.yaw = Number(params.get('yaw') ?? 0); view.tPitch = view.pitch = Number(params.get('pitch') ?? 0)
}
window.addEventListener('hashchange', () => { fromHash(); restyle() })
fromHash()
ready = true
fit(); restyle()
