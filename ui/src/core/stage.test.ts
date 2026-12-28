import { BoxGeometry, Mesh, MeshBasicMaterial, OrthographicCamera, type WebGLRenderer } from 'three'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { presets, resetDegrade, setDegrade, type Theme } from '../theme'
import { createStage, type StageLook } from './stage'

// TASTE-301 acceptance: switching the theme makes no new renderer and no new geometry; after teardown no canvas and no
// listener is left. jsdom has no WebGL, so the renderer is a stand-in with the same surface the stage uses.
function fakeRenderer() {
  const canvas = document.createElement('canvas')
  return {
    domElement: canvas,
    setPixelRatio: vi.fn(), setSize: vi.fn(), setClearColor: vi.fn(), clear: vi.fn(), render: vi.fn(),
    dispose: vi.fn(), forceContextLoss: vi.fn(),
    outputColorSpace: '', toneMapping: 0, autoClear: true,
  }
}

function themeSource(start: Theme) {
  let theme = start
  const listeners = new Set<(t: Theme) => void>()
  return {
    get: () => theme,
    subscribe: (l: (t: Theme) => void) => { listeners.add(l); return () => { listeners.delete(l) } },
    set(next: Theme) { theme = next; listeners.forEach(l => l(next)) },
    get listeners() { return listeners.size },
  }
}

let frames: FrameRequestCallback[] = []
const flush = () => { const pending = frames; frames = []; pending.forEach(f => f(performance.now())) }
beforeEach(() => {
  frames = []
  vi.spyOn(window, 'requestAnimationFrame').mockImplementation((f: FrameRequestCallback) => { frames.push(f); return frames.length })
  vi.spyOn(window, 'cancelAnimationFrame').mockImplementation(() => { frames = [] })
})
afterEach(() => { vi.restoreAllMocks(); resetDegrade(); document.body.replaceChildren() })

const setup = (extra: Partial<Parameters<typeof createStage>[0]> = {}) => {
  const host = document.createElement('div')
  document.body.appendChild(host)
  const renderer = fakeRenderer()
  const create = vi.fn(() => renderer as unknown as WebGLRenderer)
  const source = themeSource(presets[0].theme)
  const restyle = vi.fn<(look: StageLook) => void>()
  const stage = createStage({ kind: 'test', host, camera: new OrthographicCamera(), createRenderer: create, theme: source, restyle, ...extra })!
  return { host, renderer, create, source, restyle, stage }
}

describe('createStage', () => {
  it('puts a transparent canvas in the host and draws once', () => {
    const { host, renderer } = setup()
    expect(host.querySelector('canvas')).toBe(renderer.domElement)
    expect(renderer.setClearColor).toHaveBeenCalledWith(0x000000, 0)
    flush()
    expect(renderer.render).toHaveBeenCalledOnce()
    flush()
    expect(renderer.render).toHaveBeenCalledOnce()
  })

  it('re-skins in place: a theme switch makes no renderer and no geometry, only a restyle and one frame', () => {
    const { create, source, restyle, stage, renderer } = setup()
    const mesh = new Mesh(new BoxGeometry(), new MeshBasicMaterial())
    stage.scene.add(mesh)
    const geometry = mesh.geometry, scene = stage.scene, canvas = renderer.domElement
    flush()
    source.set(presets.find(p => p.id === 'grid')!.theme)
    flush()
    expect(create).toHaveBeenCalledOnce()
    expect(mesh.geometry).toBe(geometry)
    expect(stage.scene).toBe(scene)
    expect(stage.renderer.domElement).toBe(canvas)
    expect(restyle).toHaveBeenCalledTimes(2)
    expect(restyle.mock.lastCall![0].texture).toBe('glow')
    expect(restyle.mock.lastCall![0].derived.slab).toBe('#19e3ff')
    expect(renderer.render).toHaveBeenCalledTimes(2)
  })

  it('keeps drawing only while the view reports movement', () => {
    let left = 3
    const { renderer } = setup({ frame: () => --left > 0 })
    for (let i = 0; i < 10; i++) flush()
    expect(renderer.render).toHaveBeenCalledTimes(3)
  })

  it('draws nothing while the window cannot be seen, and once when it comes back', () => {
    let active = false
    const listeners = new Set<(a: boolean) => void>()
    const { renderer, stage } = setup({ activity: { isActive: () => active, subscribe: l => { listeners.add(l); return () => { listeners.delete(l) } } } })
    stage.requestRender(); flush()
    expect(renderer.render).not.toHaveBeenCalled()
    active = true
    listeners.forEach(l => l(true)); flush()
    expect(renderer.render).toHaveBeenCalledOnce()
  })

  it('falls back to flat when the system asks for reduced motion', () => {
    const matchMedia = window.matchMedia
    window.matchMedia = (query: string) => ({ ...matchMedia(query), matches: query.includes('reduced-motion') })
    try {
      const { restyle, source } = setup()
      source.set(presets.find(p => p.id === 'fogCoast')!.theme)
      expect(restyle.mock.lastCall![0]).toMatchObject({ texture: 'flat', reduced: true })
      expect(restyle.mock.lastCall![0].theme.tex).toBe('holo')
    } finally { window.matchMedia = matchMedia }
  })

  it('falls back to flat in Low Power Mode or over budget, re-skins in place and comes back (TASTE-308)', () => {
    const { restyle, source, renderer } = setup()
    source.set(presets.find(p => p.id === 'grid')!.theme)
    expect(restyle.mock.lastCall![0]).toMatchObject({ texture: 'glow', degraded: [] })
    const created = vi.mocked(renderer.setSize).mock.calls.length
    setDegrade('lowPower', true)
    expect(restyle.mock.lastCall![0]).toMatchObject({ texture: 'flat', reduced: false, degraded: ['lowPower'] })
    expect(restyle.mock.lastCall![0].theme.tex).toBe('glow')
    setDegrade('lowPower', false)
    setDegrade('overBudget', true)
    expect(restyle.mock.lastCall![0]).toMatchObject({ texture: 'flat', degraded: ['overBudget'] })
    setDegrade('overBudget', false)
    expect(restyle.mock.lastCall![0]).toMatchObject({ texture: 'glow', degraded: [] })
    expect(vi.mocked(renderer.setSize).mock.calls.length).toBe(created)
  })

  it('tears down to nothing: no canvas, no listener, no frame, the context dropped and the scene freed', () => {
    const add = vi.spyOn(document, 'addEventListener'), remove = vi.spyOn(document, 'removeEventListener')
    const { host, renderer, source, stage } = setup()
    const material = new MeshBasicMaterial(), geometry = new BoxGeometry()
    const freed = [vi.spyOn(material, 'dispose'), vi.spyOn(geometry, 'dispose')]
    stage.scene.add(new Mesh(geometry, material))
    stage.requestRender()
    stage.dispose()
    expect(host.querySelector('canvas')).toBeNull()
    expect(renderer.dispose).toHaveBeenCalledOnce()
    expect(renderer.forceContextLoss).toHaveBeenCalledOnce()
    for (const spy of freed) expect(spy).toHaveBeenCalledOnce()
    expect(source.listeners).toBe(0)
    const added = add.mock.calls.map(([type, fn]) => [type, fn])
    expect(remove.mock.calls.map(([type, fn]) => [type, fn])).toEqual(expect.arrayContaining(added))
    flush()
    expect(renderer.render).not.toHaveBeenCalled()
    source.set(presets[1].theme)
    expect(frames).toHaveLength(0)
    stage.dispose()
    expect(renderer.dispose).toHaveBeenCalledOnce()
  })

  it('returns null when no WebGL context can be made', () => {
    const host = document.createElement('div')
    expect(createStage({ kind: 'test', host, camera: new OrthographicCamera(), createRenderer: () => { throw new Error('no webgl') } })).toBeNull()
    expect(host.childElementCount).toBe(0)
  })
})
