// TASTE-301: the stage every 3D view stands on (design.md §3.10). It builds a transparent renderer, reads the theme,
// tells the view when the theme changes so it can re-skin in place, draws only when something asks for a frame,
// stops while the window cannot be seen, and tears everything down at the end.
//
// What it does not do: lights, colours, materials. A view gets colours from `look.derived` (the theme model) and its
// materials from the material factory (TASTE-302); the stage never knows a colour.
import { NoToneMapping, Scene, SRGBColorSpace, WebGLRenderer, type Camera, type Material } from 'three'
import { derive, type Derived, type Texture, type Theme } from '../theme/model'
import { currentThemeSource, type ThemeSource } from '../theme/current'
import { degradeReasons, drawnTexture, subscribeDegrade, type DegradeReason } from '../theme/degrade'
import { teardownStage } from './sceneTeardown'
import { keepRenderer, takeRenderer } from './keptRenderer'
import { onBeat } from './beat'
import type { Chain } from '../filter/model'
import type { FilterSource } from '../filter/current'
import { createFilterPipeline, type FilterPipeline } from '../filter/pipeline'
import { animatedChain, drawingOf, filterDef } from '../filter/passes'

/** The theme as the stage applies it: the eight values, everything derived from them, and the texture actually drawn. */
export interface StageLook {
  theme: Theme
  derived: Derived
  /** The theme's texture, or 平涂 while degraded: reduced motion, Low Power Mode, over budget (design.md §3.10 rule 7, TASTE-106). */
  texture: Texture
  /** The system asks for reduced motion: also no camera easing, no breathing (the scenes read this). */
  reduced: boolean
  /** Why the texture fell back, empty when it did not (theme/degrade.ts). */
  degraded: DegradeReason[]
  /** FILTER: the chain laid over the drawn picture; empty when the stage takes none, or while Low Power Mode or the
   *  budget turns filters off (`drawnChain`). */
  chain: Chain
  /** FILTER: how the view draws its model — the theme's way, or 'real' when the chain holds 真实 (filter/passes/real.ts). */
  drawing: 'theme' | 'real'
}

/** FILTER: the chain actually drawn. Low Power Mode and an over-budget machine drop it whole (brief §4); reduced motion
 *  keeps it but stops its clock (a still picture is not motion). */
export const drawnChain = (chain: Chain, degraded: readonly DegradeReason[]): Chain =>
  degraded.includes('lowPower') || degraded.includes('overBudget') ? [] : chain

/** Whether the window can be seen at all, beyond `document.hidden` (the native app reports this through its bridge). */
export interface StageActivity {
  isActive(): boolean
  subscribe(listener: (active: boolean) => void): () => void
}

export interface StageOptions {
  /** What is drawn here, so that coming back finds its shaders compiled (`core/keptRenderer.ts`). */
  kind: string
  host: HTMLElement
  camera: Camera
  /** Runs once per drawn frame, before drawing. Returns true while something is still moving, so another frame follows. */
  frame?: (now: number, look: StageLook) => boolean
  /** The host's new size in CSS pixels, after the renderer has taken it: fit the camera here (to the host, whatever the
   *  bleed). `view` is the canvas itself: its size and how far its top left is outside the host's. */
  resize?: (width: number, height: number, view: StageView) => void
  /**
   * REFIT (design.md §3.10 rule 9 「不截断」): the canvas reaches past the host to the edges of this element (the page area,
   * a full-screen frame), so a model that turns, bounces or is zoomed is not cut at the host's box. The camera still
   * fits the host; the wider picture is a view offset on it. None: the canvas is the host.
   */
  bleedTo?: (host: HTMLElement) => HTMLElement | null
  /**
   * The theme (or the texture drawn) changed: set material parameters here. Called once at creation and on every change.
   * The rule (§3.10 rule 8, acceptance H) is to change parameters only — never rebuild a geometry, a model or the camera.
   */
  restyle?: (look: StageLook) => void
  /** How a frame is drawn; the default clears and renders the scene once. The material factory's holo pass replaces it. */
  draw?: (renderer: WebGLRenderer, scene: Scene, camera: Camera, look: StageLook) => void
  theme?: ThemeSource
  /** FILTER: the chain to lay over the picture. Only views that hand one in are filtered (the controller model); the lab
   *  scenes take none and are drawn exactly as before (brief §5). */
  filters?: FilterSource
  activity?: StageActivity
  /** The view's materials beyond those in the scene when it ends: what they compiled is kept for the next stage. */
  materials?: () => Iterable<Material>
  /** Moves by itself for as long as it is seen: drawn about 60 times a second at most (`onBeat`), whatever the display does. */
  steady?: boolean
  /** Upper bound on the device pixel ratio (default 2). */
  maxPixelRatio?: number
  /** Tests hand in a stand-in; a WebGL context is not available there. */
  createRenderer?: () => WebGLRenderer
}

/** The canvas as drawn: `width` × `height` CSS pixels, its top left `left`, `top` outside the host's (0 without a bleed). */
export interface StageView { width: number; height: number; left: number; top: number }

/** Where `element` is inside `ancestor` by layout alone (offsets up the positioned chain): a transform (a page sliding
 *  in) does not move it, as it would a screen rectangle. Null when `ancestor` is not up that chain. */
export function offsetWithin(element: HTMLElement, ancestor: HTMLElement): { left: number; top: number } | null {
  let left = 0, top = 0
  for (let at: HTMLElement | null = element; at !== ancestor; at = at.offsetParent as HTMLElement | null) {
    if (!at) return null
    left += at.offsetLeft; top += at.offsetTop
  }
  return { left, top }
}

export interface Stage {
  readonly renderer: WebGLRenderer
  readonly scene: Scene
  readonly camera: Camera
  /** The look currently applied. */
  readonly look: StageLook
  readonly width: number
  readonly height: number
  /** The canvas (larger than the host with a bleed). */
  readonly view: StageView
  /** Whether the canvas bleeds to an ancestor (`bleedTo`): its pixels are then that ancestor's, not the host's. */
  readonly bleeds: boolean
  /** Asks for one frame (more follow while `frame` reports movement). Ignored while the window cannot be seen. */
  requestRender(): void
  dispose(): void
}

const always: StageActivity = { isActive: () => true, subscribe: () => () => undefined }

const defaultDraw = (renderer: WebGLRenderer, scene: Scene, camera: Camera): void => {
  renderer.clear()
  renderer.render(scene, camera)
}

/** Builds the stage, or returns null when WebGL is not available (the view then shows its flat picture). */
export function createStage(options: StageOptions): Stage | null {
  const { host, camera } = options
  const source = options.theme ?? currentThemeSource
  const activity = options.activity ?? always
  let renderer: WebGLRenderer
  try {
    renderer = options.createRenderer?.() ?? takeRenderer(options.kind) ?? new WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' })
  } catch {
    return null
  }
  // No background of its own (§3.10 rule 1): the slab or the page shows through. Colours come from materials only,
  // so nothing between them and the screen: no tone mapping.
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, options.maxPixelRatio ?? 2))
  renderer.outputColorSpace = SRGBColorSpace
  renderer.toneMapping = NoToneMapping
  renderer.setClearColor(0x000000, 0)
  renderer.autoClear = false
  renderer.domElement.setAttribute('aria-hidden', 'true')
  host.appendChild(renderer.domElement)
  const scene = new Scene()
  const draw = options.draw ?? defaultDraw

  // TASTE-308: one fallback for the page and the stage (theme/degrade.ts): any reason draws 全息 and 辉光 as 平涂.
  const lookOf = (theme: Theme): StageLook => {
    const degraded = degradeReasons(), reduced = degraded.includes('reduced'), texture: Texture = drawnTexture(theme.tex)
    const chain = drawnChain(options.filters?.get() ?? [], degraded)
    // Derived for the texture actually drawn: the slab under a model is solid again when 全息 falls back to 平涂.
    return { theme, derived: derive({ ...theme, tex: texture }), texture, reduced, degraded, chain, drawing: drawingOf(chain.map(step => step.id)) }
  }
  let look = lookOf(source.get())

  let filters: FilterPipeline | null = null
  let frameHandle: number | null = null
  let disposed = false
  const visible = () => !disposed && activity.isActive() && !document.hidden
  const tick = (now: number): void => {
    frameHandle = null
    if (!visible()) return
    if (options.steady && !onBeat(now)) { schedule(); return }
    // The host may have moved inside the ancestor it bleeds to without changing size (nothing observes a move).
    if (bleeds) resize()
    let moving = options.frame?.(now, look) ?? false
    draw(renderer, scene, camera, look)
    // FILTER: an empty chain stops here — the canvas is what it always was.
    if (look.chain.length) {
      filters ??= createFilterPipeline(renderer, filterDef)
      filters.apply(look.chain, { time: look.reduced ? 0 : now / 1000, ratio: renderer.getPixelRatio(), derived: look.derived }, scene, camera)
      if (!look.reduced && animatedChain(look.chain.map(step => step.id))) moving = true
    }
    if (moving) schedule()
  }
  // A parked loop asks for no frames at all: an armed requestAnimationFrame alone keeps the compositor busy every vsync.
  const schedule = (): void => { if (frameHandle === null && visible()) frameHandle = window.requestAnimationFrame(tick) }
  const park = (): void => { if (frameHandle !== null) window.cancelAnimationFrame(frameHandle); frameHandle = null }

  const restyle = (): void => {
    options.restyle?.(look)
    schedule()
  }
  const onTheme = (theme: Theme): void => { look = lookOf(theme); restyle() }
  const onReduced = (): void => onTheme(look.theme)
  // A new chain needs no restyle (materials are the theme's) unless it changes the drawing (真实): one frame through it.
  const onChain = (): void => {
    const before = look.drawing
    look = lookOf(look.theme)
    if (look.drawing !== before) restyle(); else schedule()
  }
  // A restored window gets one frame: the drawing buffer may have been dropped while it was hidden.
  const onVisibility = (): void => { if (visible()) schedule(); else park() }

  let width = 0, height = 0
  let view: StageView = { width: 0, height: 0, left: 0, top: 0 }
  const bleeds = !!options.bleedTo
  // Looked up again whenever the stage measures: a host that is moved (a lab scene going full screen) bleeds to the
  // frame it is in now.
  let bounds: HTMLElement | null = null
  if (bleeds) {
    // The canvas leaves the host's box; the host must be what it is placed against.
    if (!host.style.position && getComputedStyle(host).position === 'static') host.style.position = 'relative'
    Object.assign(renderer.domElement.style, { position: 'absolute', maxWidth: 'none', maxHeight: 'none' })
  }
  const resize = (): void => {
    const w = Math.max(host.clientWidth, 1), h = Math.max(host.clientHeight, 1)
    const into = options.bleedTo?.(host) ?? null
    if (into !== bounds) { if (bounds) observer.unobserve(bounds); bounds = into; if (bounds) observer.observe(bounds) }
    let next: StageView = { width: w, height: h, left: 0, top: 0 }
    const at = bounds ? offsetWithin(host, bounds) : null
    // Exactly the ancestor's box, to the fraction: the canvas's pixels are then that box's own coordinates, which is what
    // lets a view hand out a projected point as a point of the page (no rounding to drift a line off its part).
    if (bounds && at) next = { left: at.left, top: at.top, width: Math.max(1, bounds.clientWidth), height: Math.max(1, bounds.clientHeight) }
    if (w === width && h === height && next.width === view.width && next.height === view.height && next.left === view.left && next.top === view.top) return
    width = w; height = h; view = next
    renderer.setSize(view.width, view.height, false)
    if (bleeds) Object.assign(renderer.domElement.style, { left: `${-view.left}px`, top: `${-view.top}px`, width: `${view.width}px`, height: `${view.height}px` })
    options.resize?.(w, h, view)
    // The camera was fitted to the host; the canvas shows more of the same picture around it.
    const offset = camera as Camera & { setViewOffset?: (fw: number, fh: number, x: number, y: number, w: number, h: number) => void; clearViewOffset?: () => void }
    if (view.width !== w || view.height !== h) offset.setViewOffset?.(w, h, -view.left, -view.top, view.width, view.height)
    else if (bleeds) offset.clearViewOffset?.()
    schedule()
  }

  const unsubscribeTheme = source.subscribe(onTheme)
  const unsubscribeActivity = activity.subscribe(onVisibility)
  const unsubscribeDegrade = subscribeDegrade(onReduced)
  const unsubscribeChain = options.filters?.subscribe(onChain)
  document.addEventListener('visibilitychange', onVisibility)
  const observer = new ResizeObserver(resize)
  observer.observe(host)
  // A host placed by its style (the controller standing on the slab) moves while no frame is being drawn.
  const moved = bleeds ? new MutationObserver(() => resize()) : null
  moved?.observe(host, { attributes: true, attributeFilter: ['style', 'class'] })
  resize()
  options.restyle?.(look)
  schedule()

  return {
    renderer, scene, camera,
    get look() { return look },
    get width() { return width },
    get height() { return height },
    get view() { return view },
    bleeds,
    requestRender: schedule,
    dispose() {
      if (disposed) return
      disposed = true
      park()
      unsubscribeTheme()
      unsubscribeActivity()
      unsubscribeDegrade()
      unsubscribeChain?.()
      filters?.dispose()
      document.removeEventListener('visibilitychange', onVisibility)
      observer.disconnect()
      moved?.disconnect()
      if (options.createRenderer || !keepRenderer(options.kind, renderer, scene, options.materials?.())) teardownStage(renderer, scene)
    },
  }
}
