// TASTE-302: the materials of every 3D view, by role, in the three textures of design.md §3.10 rule 3.
// The roles are those of the flat interface: 光 (selected / pressed / pointed at), 警 (conflict, danger), and neutral —
// the white shell and the dark inner parts. Each role has one material per texture, made once; a theme change only
// sets their uniforms (§3.10 rule 8). Every colour comes from the theme model's `derive()`; this file has none of its own.
//
// Own colours (§3.10 rule 4: the light bar, gems, ink strokes) get the same three drawings through `own()`, coloured
// by the thing itself rather than the theme.
import { BackSide, Color, DoubleSide, ShaderMaterial, Vector2, type Camera, type Material, type Scene, type WebGLRenderer } from 'three'
import { LineMaterial } from 'three/examples/jsm/lines/LineMaterial.js'
import { BLACK, contrast, distance, isHex, mix, readable, WHITE } from '../theme/color'
import { FOCUS_NEAR, NEAR, type Derived, type Texture } from '../theme/model'
import type { StageLook } from './stage'

// ── The colours a 3D view needs, all from `derive()` ──

/** Three flat tones: lit, middle, shaded. */
export type Tones = [string, string, string]

export interface SolidColors {
  /** The white shell and the dark inner parts, in three tones. */
  shell: Tones
  core: Tones
  /** The symbols printed on neutral keys (flat). */
  mark: string
  /** Outline round the white shell when the slab is too light for it; null when not needed. */
  outline: string | null
  /** The flat shadow on the slab, and on the page (for things not standing on the slab). */
  shadow: string
  paperShadow: string
  /** Neutral lines: the hologram's tint and the glowing edges. */
  line: string
  /** The glow texture's solid body (dark on dark themes, the page colour on light ones). */
  glowBody: Tones
  acid: string
  alert: string
  /**
   * Guards (design.md §3.9 carried into 3D; dispatch decision of 2026-12-04). Players make their own themes, so these are
   * rules, not fixes to presets.
   * - `fillLight`: 光 is too close to the neutral line colour (光网): a selected part is filled solid with 光 in every texture.
   * - `stripeAlert`: 光 is too close to 警 (混凝土): a conflicting part is striped, so the two states differ in shape.
   * - `alertLine`: 警 is too close to 字 (红线): a conflicting part is filled solid with 警 and outlined in this colour; null when not needed.
   */
  fillLight: boolean
  stripeAlert: boolean
  /** The second colour of the stripes. */
  stripe: string
  alertLine: string | null
}

/**
 * The 3D derivations on top of the theme model. Pure; `texture` is the one actually drawn (it may be 平涂 under reduced
 * motion). `shellColor` is the player's shell (an own colour, design.md §3.10 rule 4); the outline check follows it.
 */
export function deriveSolid(d: Derived, texture: Texture, shellColor: string = WHITE): SolidColors {
  const { darkest, lightest, ink, slab, slabBase, acid, alert, paper } = d
  // When the slab is itself the darkest colour (混凝土), the dark parts would sink into it: lift them as a group.
  const lift = contrast(darkest, slabBase) < 1.6 ? 0.22 : 0
  // A line in the slab's hue; where the slab colour itself would vanish, the same hue pressed toward whichever end stands
  // off the slab (darker on a light slab, lighter on a dark one such as 混凝土).
  const line = contrast(slab, slabBase) > 1.4 ? slab : mix(slab, readable(slabBase, [lightest, darkest]), 0.55)
  const glowBase = d.dark ? darkest : paper
  return {
    shell: [shellColor, mix(shellColor, ink, 0.09), mix(shellColor, ink, 0.22)],
    core: [mix(darkest, lightest, 0.2 + lift), mix(darkest, lightest, 0.1 + lift), mix(darkest, lightest, lift)],
    // On the shell, not on the page: 字 is light on dark themes and would vanish on a white key.
    mark: mix(shellColor, readable(shellColor, [lightest, darkest]), 0.6),
    outline: contrast(shellColor, slabBase) < NEAR ? darkest : null,
    shadow: mix(slabBase, BLACK, 0.24),
    paperShadow: d.dark ? mix(paper, lightest, 0.1) : mix(paper, BLACK, 0.14),
    line,
    // Light themes keep the page colour for the body, so 辉光 reads as lines of light rather than a heavy dark block.
    glowBody: [mix(glowBase, line, 0.1), mix(glowBase, line, 0.06), d.dark ? darkest : mix(paper, ink, 0.06)],
    acid, alert,
    fillLight: distance(acid, line) < FOCUS_NEAR,
    stripeAlert: distance(acid, alert) < FOCUS_NEAR,
    stripe: readable(alert, [lightest, darkest]),
    alertLine: distance(alert, ink) < FOCUS_NEAR ? readable(alert, [lightest, darkest]) : null,
  }
}

// ── Shaders ──

const viewVertex = /* glsl */ `
varying vec3 vNormal;
void main() {
  vNormal = normalize(normalMatrix * normal);
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
}`
/** 平涂: a fixed white light, the result cut into three solid tones. No highlight, no environment. Optional stripes. */
const bandsFragment = /* glsl */ `
uniform vec3 c0; uniform vec3 c1; uniform vec3 c2; uniform vec3 stripe; uniform float stripes;
varying vec3 vNormal;
void main() {
  vec3 n = normalize(vNormal) * (gl_FrontFacing ? 1.0 : -1.0);
  float lit = dot(n, normalize(vec3(-0.45, 0.6, 0.66)));
  vec3 c = lit > 0.42 ? c0 : lit > 0.02 ? c1 : c2;
  if (stripes > 0.5 && mod(gl_FragCoord.x + gl_FragCoord.y, 14.0) < 6.0) c = stripe;
  gl_FragColor = vec4(c, 1.0);
  #include <colorspace_fragment>
}`
/**
 * 全息: translucent, brighter toward the silhouette, with still scan lines in screen pixels (no frames needed). Drawn in
 * one pass although double-sided (`forceSinglePass`): the depth prepass already hides the back faces, and three's
 * two-pass path would draw every triangle twice.
 */
const holoFragment = /* glsl */ `
uniform vec3 tint; uniform float base; uniform float rim; uniform float scan;
varying vec3 vNormal;
void main() {
  vec3 n = normalize(vNormal);
  float edge = 1.0 - abs(n.z);
  float a = base + rim * pow(edge, 2.2);
  float line = mod(gl_FragCoord.y, 4.0) < 1.6 ? 1.0 : 1.0 - scan;
  gl_FragColor = vec4(tint * (0.75 + 0.5 * edge), clamp(a * line, 0.0, 1.0));
  #include <colorspace_fragment>
}`
/** The outline: back faces pushed out along the normal. */
const hullVertex = /* glsl */ `
uniform float width;
void main() {
  vec4 view = modelViewMatrix * vec4(position, 1.0);
  view.xyz += normalize(normalMatrix * normal) * width;
  gl_Position = projectionMatrix * view;
}`
const solidFragment = /* glsl */ `
uniform vec3 tint;
void main() { gl_FragColor = vec4(tint, 1.0);
  #include <colorspace_fragment>
}`

/**
 * The model's body (TASTE-303): one mesh holds shell, dark parts and light bar, told apart by the baked per-vertex
 * `dsRole` (0 shell, 1 dark parts, 2 light bar; see core/dualsenseRoles.ts). A mesh without the attribute reads 0: shell.
 */
const roleVertex = /* glsl */ `
attribute float dsRole;
varying vec3 vNormal; varying float vRole;
void main() {
  vNormal = normalize(normalMatrix * normal);
  vRole = dsRole;
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
}`
/** 平涂 / 辉光 body: the three-tone cut of {@link bandsFragment}, three tones per role (`tones[role * 3 + band]`). */
const roleBandsFragment = /* glsl */ `
uniform vec3 tones[9];
varying vec3 vNormal; varying float vRole;
void main() {
  vec3 n = normalize(vNormal) * (gl_FrontFacing ? 1.0 : -1.0);
  float lit = dot(n, normalize(vec3(-0.45, 0.6, 0.66)));
  int band = lit > 0.42 ? 0 : lit > 0.02 ? 1 : 2;
  int role = int(clamp(floor(vRole + 0.5), 0.0, 2.0));
  gl_FragColor = vec4(tones[role * 3 + band], 1.0);
  #include <colorspace_fragment>
}`
/** 全息 body: {@link holoFragment} with a tint and a base opacity per role. */
const roleHoloFragment = /* glsl */ `
uniform vec3 tints[3]; uniform float bases[3]; uniform float rim; uniform float scan;
varying vec3 vNormal; varying float vRole;
void main() {
  int role = int(clamp(floor(vRole + 0.5), 0.0, 2.0));
  vec3 n = normalize(vNormal);
  float edge = 1.0 - abs(n.z);
  float a = bases[role] + rim * pow(edge, 2.2);
  float line = mod(gl_FragCoord.y, 4.0) < 1.6 ? 1.0 : 1.0 - scan;
  gl_FragColor = vec4(tints[role] * (0.75 + 0.5 * edge), clamp(a * line, 0.0, 1.0));
  #include <colorspace_fragment>
}`

const bands = () => new ShaderMaterial({ name: 'stage-flat', uniforms: { c0: { value: new Color() }, c1: { value: new Color() }, c2: { value: new Color() }, stripe: { value: new Color() }, stripes: { value: 0 } }, vertexShader: viewVertex, fragmentShader: bandsFragment, side: DoubleSide })
const holo = () => new ShaderMaterial({ name: 'stage-holo', uniforms: { tint: { value: new Color() }, base: { value: 0.14 }, rim: { value: 0.8 }, scan: { value: 0.55 } }, vertexShader: viewVertex, fragmentShader: holoFragment, transparent: true, depthWrite: false, side: DoubleSide, forceSinglePass: true })
const solid = (name: string) => new ShaderMaterial({ name, uniforms: { tint: { value: new Color() } }, vertexShader: viewVertex, fragmentShader: solidFragment })
const hull = (name: string) => new ShaderMaterial({ name, uniforms: { width: { value: 0.0016 }, tint: { value: new Color() } }, vertexShader: hullVertex, fragmentShader: solidFragment, side: BackSide })
const nine = () => Array.from({ length: 9 }, () => new Color())
const roleBands = (name: string) => new ShaderMaterial({ name, uniforms: { tones: { value: nine() } }, vertexShader: roleVertex, fragmentShader: roleBandsFragment, side: DoubleSide })
const roleHolo = () => new ShaderMaterial({ name: 'stage-body-holo', uniforms: { tints: { value: [new Color(), new Color(), new Color()] }, bases: { value: [0.14, 0.24, 0.5] }, rim: { value: 0.8 }, scan: { value: 0.55 } }, vertexShader: roleVertex, fragmentShader: roleHoloFragment, transparent: true, depthWrite: false, side: DoubleSide, forceSinglePass: true })
const glowLine = (width: number, opacity: number) => new LineMaterial({ linewidth: width, transparent: opacity < 1, opacity, depthWrite: false, toneMapped: false })

export type Role = 'shell' | 'core' | 'light' | 'alert'
export const stageRoles: readonly Role[] = ['shell', 'core', 'light', 'alert']

/** One role's materials: one per texture, and the three layers of a glowing edge (a line and two halos). */
export interface RoleLooks {
  flat: ShaderMaterial
  holo: ShaderMaterial
  glow: ShaderMaterial
  edge: [LineMaterial, LineMaterial, LineMaterial]
}
const makeRole = (): RoleLooks => ({ flat: bands(), holo: holo(), glow: bands(), edge: [glowLine(1.4, 1), glowLine(5, 0.32), glowLine(12, 0.1)] })

/** A thing whose colour is its content (registered in TASTE-307): drawn in the theme's texture, coloured by itself. */
export interface OwnLook extends RoleLooks {
  /** Changes the thing's own colour (the player's light-bar colour, another gem). */
  set(color: string, edge?: string): void
}

const set3 = (m: ShaderMaterial, c: Tones) => { m.uniforms.c0.value.set(c[0]); m.uniforms.c1.value.set(c[1]); m.uniforms.c2.value.set(c[2]) }
/** Sets a body's nine tones: shell, dark parts, light bar. */
const set9 = (m: ShaderMaterial, ...roles: [Tones, Tones, Tones]) => roles.flat().forEach((c, i) => (m.uniforms.tones.value as Color[])[i].set(c))
const steps = (color: string, toward: string): Tones => [color, mix(color, toward, 0.18), mix(color, toward, 0.38)]

/**
 * TASTE-304: the ten colours of the model body drawn 平涂 at rest: shell, dark parts and light bar in three tones each
 * (`tones[role * 3 + band]`, as the body shader picks them), then the face-button marks. The flat first frame paints
 * its baked picture with these, so it matches the model's first frame exactly.
 */
export function flatBodyTones(d: Derived, shell: string = WHITE, lightBar: string | null = null): string[] {
  const c = deriveSolid(d, 'flat', shell)
  return [...c.shell, ...c.core, ...steps(lightBar ?? c.acid, d.darkest), c.mark]
}

/** The model's body in each texture: shell, dark parts and light bar in one material, by the `dsRole` attribute. */
export interface BodyLooks {
  flat: ShaderMaterial
  holo: ShaderMaterial
  glow: ShaderMaterial
}

export interface StageMaterials {
  readonly colors: SolidColors
  readonly texture: Texture
  role: Record<Role, RoleLooks>
  body: BodyLooks
  /** The body material of the current texture (a neutral part of the model wears it too). */
  bodyMaterial(): Material
  /** The player's shell colour (`#rrggbb`), or null for the white shell. An own colour: the theme does not change it. */
  setShell(color: string | null): void
  /** The light bar's colour (`#rrggbb`), or null for the theme's 光 (design.md §3.9). An own colour once set. */
  setLightBar(color: string | null): void
  /** The light bar's colour as drawn: the player's, or the theme's 光 (null before the first theme). 真实 lights it too. */
  lightBar(): string | null
  /** The material a part of this role wears in the current texture (the guards are applied here). */
  materialFor(role: Role): Material
  /** The glowing edge layers for this role (shown only in 辉光). */
  edgeFor(role: Role): RoleLooks['edge']
  /** The outline a part of this role needs in the current texture and theme, or null. `kind` is the part's own neutral role. */
  hullFor(role: Role, kind: 'shell' | 'core'): ShaderMaterial | null
  shadow: ShaderMaterial
  paperShadow: ShaderMaterial
  /** Draws a mesh into the depth buffer only (the hologram's first pass). */
  depth: ShaderMaterial
  own(color: string, edge?: string): OwnLook
  ownMaterial(look: OwnLook): Material
  /** Gives back an own look that is no longer drawn (an undone stroke): it is forgotten and its materials freed. */
  release(look: OwnLook): void
  /** Sets every parameter from the stage's look. Makes nothing new. */
  restyle(look: StageLook): void
  /** The canvas size in device pixels, for the glowing lines' widths. */
  setResolution(width: number, height: number): void
  /**
   * The stage's `draw`: in 全息, first the depth of everything on layer {@link DEPTH_LAYER}, then the colour, so only the
   * front-most surface of a translucent model is seen.
   */
  draw(renderer: WebGLRenderer, scene: Scene, camera: Camera, look: StageLook): void
  /** Every material there is now. */
  all(): Material[]
  dispose(): void
}

/** Layer a mesh joins to take part in the hologram's depth pass. */
export const DEPTH_LAYER = 1

export function createStageMaterials(): StageMaterials {
  const role: Record<Role, RoleLooks> = { shell: makeRole(), core: makeRole(), light: makeRole(), alert: makeRole() }
  const body: BodyLooks = { flat: roleBands('stage-body-flat'), holo: roleHolo(), glow: roleBands('stage-body-glow') }
  const outline = hull('stage-outline'), alertOutline = hull('stage-alert-outline')
  const shadow = solid('stage-shadow'), paperShadow = solid('stage-paper-shadow')
  const depth = new ShaderMaterial({ name: 'stage-depth', vertexShader: viewVertex, fragmentShader: 'void main() { gl_FragColor = vec4(0.0); }', colorWrite: false, side: DoubleSide })
  const owned: { look: OwnLook; color: string; edge: string }[] = []
  const size = new Vector2(1, 1)
  let colors: SolidColors | null = null
  let texture: Texture = 'flat'
  let darkest = BLACK, glowBase = BLACK
  let derived: Derived | null = null
  let shellColor = WHITE, barColor: string | null = null

  const paintOwn = (entry: { look: OwnLook; color: string; edge: string }) => {
    const { look, color, edge } = entry
    set3(look.flat, steps(color, darkest))
    look.holo.uniforms.tint.value.set(color); look.holo.uniforms.base.value = 0.42
    set3(look.glow, steps(mix(glowBase, color, 0.3), glowBase))
    look.edge.forEach(m => m.color.set(edge))
  }

  const paintBody = (c: SolidColors) => {
    const bar = barColor ?? c.acid
    set9(body.flat, c.shell, c.core, steps(bar, darkest))
    const tints = body.holo.uniforms.tints.value as Color[]
    tints[0].set(c.line); tints[1].set(c.line); tints[2].set(bar)
    const glowCore: Tones = [mix(c.glowBody[2], c.line, 0.04), c.glowBody[2], c.glowBody[2]]
    // The light bar is a light: in 辉光 it glows more than a lit key's body does.
    set9(body.glow, c.glowBody, glowCore, steps(mix(c.glowBody[2], bar, 0.6), c.glowBody[2]))
  }
  /** Everything that depends on the theme and the two own colours. */
  const paint = () => {
    if (!derived) return
    const d = derived, c = deriveSolid(d, texture, shellColor)
    colors = c; darkest = d.darkest; glowBase = c.glowBody[2]
    set3(role.shell.flat, c.shell); set3(role.core.flat, c.core)
    set3(role.light.flat, steps(c.acid, d.darkest)); set3(role.alert.flat, steps(c.alert, d.darkest))
    role.alert.flat.uniforms.stripes.value = c.stripeAlert ? 1 : 0
    role.alert.flat.uniforms.stripe.value.set(c.stripe)
    role.shell.holo.uniforms.tint.value.set(c.line); role.core.holo.uniforms.tint.value.set(c.line); role.core.holo.uniforms.base.value = 0.24
    role.light.holo.uniforms.tint.value.set(c.acid); role.light.holo.uniforms.base.value = 0.5
    role.alert.holo.uniforms.tint.value.set(c.alert); role.alert.holo.uniforms.base.value = 0.5
    set3(role.shell.glow, c.glowBody)
    set3(role.core.glow, [mix(c.glowBody[2], c.line, 0.04), c.glowBody[2], c.glowBody[2]])
    set3(role.light.glow, steps(mix(c.glowBody[2], c.acid, 0.35), c.glowBody[2]))
    set3(role.alert.glow, steps(mix(c.glowBody[2], c.alert, 0.35), c.glowBody[2]))
    role.shell.edge.forEach(m => m.color.set(c.line)); role.core.edge.forEach((m, i) => { m.color.set(c.line); m.opacity = [0.75, 0.2, 0.06][i] })
    role.light.edge.forEach(m => m.color.set(c.acid)); role.alert.edge.forEach(m => m.color.set(c.alert))
    outline.uniforms.tint.value.set(c.outline ?? d.darkest)
    alertOutline.uniforms.tint.value.set(c.alertLine ?? d.darkest); alertOutline.uniforms.width.value = 0.0024
    shadow.uniforms.tint.value.set(c.shadow); paperShadow.uniforms.tint.value.set(c.paperShadow)
    paintBody(c)
    owned.forEach(paintOwn)
  }
  const ownColor = (color: string | null): string | null => color !== null && isHex(color) ? color.toLowerCase() : null

  const pick = (looks: RoleLooks): Material => texture === 'flat' ? looks.flat : texture === 'holo' ? looks.holo : looks.glow
  const api: StageMaterials = {
    get colors() { if (!colors) throw new Error('stage materials used before restyle'); return colors },
    get texture() { return texture },
    role, shadow, paperShadow, depth,
    materialFor(r) {
      const c = api.colors
      if (r === 'light' && c.fillLight) return role.light.flat
      if (r === 'alert' && (c.stripeAlert || c.alertLine)) return role.alert.flat
      return pick(role[r])
    },
    edgeFor: r => role[r].edge,
    hullFor(r, kind) {
      const c = api.colors
      if (r === 'alert' && c.alertLine) return alertOutline
      return texture === 'flat' && c.outline !== null && kind === 'shell' && (r === 'shell' || r === 'core') ? outline : null
    },
    own(color, edge = color) {
      const look = Object.assign(makeRole(), { set(next: string, nextEdge = next) { entry.color = next; entry.edge = nextEdge; paintOwn(entry) } })
      const entry = { look, color, edge }
      owned.push(entry)
      look.edge.forEach(m => m.resolution.copy(size))
      paintOwn(entry)
      return look
    },
    ownMaterial: look => pick(look),
    release(look) {
      const at = owned.findIndex(entry => entry.look === look)
      if (at < 0) return
      owned.splice(at, 1)
      ;[look.flat, look.holo, look.glow, ...look.edge].forEach(m => m.dispose())
    },
    restyle(look) {
      texture = look.texture
      derived = look.derived
      paint()
    },
    body,
    bodyMaterial: () => texture === 'flat' ? body.flat : texture === 'holo' ? body.holo : body.glow,
    setShell(color) {
      const next = ownColor(color) ?? WHITE
      if (next === shellColor) return
      shellColor = next
      paint()
    },
    lightBar: () => barColor ?? colors?.acid ?? null,
    setLightBar(color) {
      const next = ownColor(color)
      if (next === barColor) return
      barColor = next
      if (colors) paintBody(colors)
    },
    setResolution(width, height) {
      size.set(width, height)
      for (const looks of [...Object.values(role), ...owned.map(o => o.look)]) looks.edge.forEach(m => m.resolution.copy(size))
    },
    draw(renderer, scene, camera, look) {
      renderer.clear()
      if (look.texture === 'holo') {
        const layers = camera.layers.mask
        camera.layers.set(DEPTH_LAYER); scene.overrideMaterial = depth
        renderer.render(scene, camera)
        scene.overrideMaterial = null; camera.layers.mask = layers
      }
      renderer.render(scene, camera)
    },
    all: () => [
      ...[...Object.values(role), ...owned.map(o => o.look)].flatMap(looks => [looks.flat, looks.holo, looks.glow, ...looks.edge]),
      outline, alertOutline, shadow, paperShadow, depth, body.flat, body.holo, body.glow,
    ],
    dispose() { for (const material of api.all()) material.dispose() },
  }
  return api
}
