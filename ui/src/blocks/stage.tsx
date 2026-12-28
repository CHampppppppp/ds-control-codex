// blocks-bench-lab · the blocks the workshop (TASTE-514) and the lab (TASTE-515) were missing.
//   • `FullScreen`: one thing takes the whole window (a 3D scene); the top bar, the tabs and the section bar give way, the
//     bottom bar stays (the pad layer puts the footer inside the open dialog, as for a moment). Esc / ○ goes back.
//   • `SlabPanel`: an area drawn straight on the slab, no card under it (an editor, a 3D scene): the slab's colours, a big
//     title and a big reading; the self-drawn plots inside take the slab's pens (theme/pens `PenSurface`). `stage`: its body is a frame a 3D scene stands in (the scenes have no background of their
//     own, so the slab shows through).
//   • `centredSlab`: where a page puts the slab for something standing in the middle of it (the confirmation's trial).
//   • `SceneLayout` (REFIT, design.md §3.12 场景页): a page whose protagonist is a scene. The scene takes everything left
//     of one side column, from the bar above to the bottom bar; full screen is the same page with the bars above gone —
//     the side column stays, so an option is still changed while looking at what it does.
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { useMomentCue } from '../pad/cues'
import { PenSurface } from '../theme/pens'
import { RenameButton } from './buttons'
import { TextField } from './fields'
import { restSlab, type SlabFrame, type SlabSpec } from './slabGeometry'
import { useSlabGeometry, type SlabPlace } from './Slab'
import { listDetailGutter, usePaneHeight } from './layout'
import { splitAt, type Split } from './edgeRoom'
import { prototypeMin, refuse } from './prototypes'
import './stage.css'

export function FullScreen({ label, onClose, bar, children, scene }: {
  /** Its accessible name (the experiment's name). */
  label: string
  /** Esc / ○, or the page's own 退出全屏. The page stops rendering it. */
  onClose: () => void
  /** One row above (what is happening, and the way out); its last control is pushed to the right. */
  bar?: ReactNode
  /** What fills the rest of the window: it is given the whole height left (no page measures it). */
  children: ReactNode
  /** The body is a `SceneLayout`: no room round it (the scene runs to the window's edges). */
  scene?: boolean
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useMomentCue(true)   // the whole screen changes, like a moment (TASTE-406): its cue with its 300 ms wipe
  useLayoutEffect(() => {
    const dialog = ref.current
    if (!dialog) return
    const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (!dialog.open) { if (typeof dialog.showModal === 'function') dialog.showModal(); else dialog.setAttribute('open', '') }
    // A scene page opens on its side column (the way out is there), not on the scene's help mark.
    const stop = ':is(button, [tabindex="0"], input, select, textarea):not([disabled])'
    ;(dialog.querySelector<HTMLElement>(`.b-scene-side ${stop}`) ?? dialog.querySelector<HTMLElement>(stop))?.focus({ preventScroll: true })
    // Back where it was (the page's 全屏 button) once the full screen is gone.
    return () => { if (opener?.isConnected) opener.focus({ preventScroll: true }) }
  }, [])
  return <dialog ref={ref} className="b-full" data-scene={scene || undefined} aria-label={label}
    // Only this layer: a dialog opened inside it (the dice's options) sends its own `cancel` through here too.
    onCancel={event => { event.preventDefault(); if (event.target === event.currentTarget) onClose() }}>
    {bar && <div className="b-full-bar">{bar}</div>}
    <div className="b-full-body">{children}</div>
  </dialog>
}

/** A panel's name that can be changed where it stands: the shared pencil turns the title into the same words being edited
 *  (`look="title"`: no box). Kept, given up or left, the title is back, and the focus with the pencil unless it went on. */
function NamedTitle({ title, rename }: { title: string; rename: SlabRename }) {
  const [naming, setNaming] = useState(false)
  const pencil = useRef<HTMLButtonElement>(null), returning = useRef(false)
  useEffect(() => { if (!naming && returning.current) { returning.current = false; pencil.current?.focus({ preventScroll: true }) } }, [naming])
  // After the event that ended it: a press elsewhere has moved the focus there by then.
  const end = () => setTimeout(() => {
    const at = document.activeElement
    returning.current = !at || at === document.body || at.matches('.b-slab-panel-name input')
    setNaming(false)
  })
  return <div className="b-slab-panel-name">
    {naming
      ? <TextField look="title" openEditing label={rename.label} value={title} maxLength={rename.maxLength} onEnd={end}
        onCommit={text => { const next = text.trim(); if (next && next !== title) rename.onCommit(next) }} />
      : <><h2 className="b-slab-panel-title">{title}</h2><RenameButton ref={pencil} of={title} onClick={() => setNaming(true)} /></>}
  </div>
}
interface SlabRename { /** The box's accessible name. */ label: string; maxLength?: number; onCommit: (name: string) => void }

export function SlabPanel({ title, rename, reading, hint, actions, foot, children, label, stage, canvas, big, side }: {
  /** The big title (36): the name of what is being made. */
  title?: ReactNode
  /** The title (a string) is the thing's own name and can be changed here, with the shared pencil. */
  rename?: SlabRename
  /** A big number beside the title (a level, a length, a count). */
  reading?: ReactNode
  /** One sentence under the title. */
  hint?: ReactNode
  /** At the head's right end. */
  actions?: ReactNode
  /** Under the body (the editor's keys, a row of buttons). */
  foot?: ReactNode
  children?: ReactNode
  /** The accessible name when `title` is not plain text. */
  label?: string
  /** The body is a frame for a 3D scene: no padding, at least 360 high, everything in it stacked in one cell (the
   *  scene, then a hint over it). The page's slab must be behind it. */
  stage?: boolean
  /** ST-01 (STAGE 编辑画布): the page's whole layout. The head (title, hint, the big `reading`, `actions`) and `foot` (the
   *  tools, then an `ActionRow`) stand on the paper; the body is one straight canvas across the stage in the slab's colours,
   *  as tall as is left down to the bottom bar (at least `prototypeMin.canvasHeight`). No slab under it: the page moves it off, `useSlab(noSlab)`. */
  canvas?: boolean
  /** ST-01: `reading` in the moment's size (a time, a length, a trial's value: the page's one big reading). */
  big?: boolean
  /** ST-12 (STAGE 编辑画布): `canvas` only. The numbers that change what the canvas shows, one column on the paper beside it
   *  (at least `prototypeMin.canvasSide`), as tall as the canvas and scrolling inside itself: the picture stays in sight
   *  while a number is changed. Without it the canvas runs across the stage as before. */
  side?: ReactNode
}) {
  const panel = useRef<HTMLElement>(null)
  usePaneHeight(!!canvas, panel)
  refuse(side && !canvas ? 'SlabPanel: side 要和 canvas 一起给（docs/ui-rules.md §页面原型）' : undefined)
  if (canvas) {
    refuse(stage ? 'SlabPanel: canvas 和 stage 只给一个（docs/ui-rules.md §页面原型）' : undefined)
    const sheet = <div className="b-editcanvas" data-surface="slab"><PenSurface value="slab">{children}</PenSurface></div>
    return <section ref={panel} className="b-editcanvas-panel" data-layout="canvas" data-prototype="canvas" aria-label={label ?? (typeof title === 'string' ? title : undefined)}
      style={{ ['--b-canvas-min' as string]: `${prototypeMin.canvasHeight}px` }}>
      <header className="b-editcanvas-head">
        <div className="b-editcanvas-names">
          {title && <h2 className="b-editcanvas-title">{title}</h2>}
          {hint && <p className="b-editcanvas-hint">{hint}</p>}
        </div>
        {reading != null && reading !== false && <output className="b-slab-panel-reading" data-big={big || undefined}>{reading}</output>}
        {actions && <div className="b-editcanvas-actions">{actions}</div>}
      </header>
      {side ? <div className="b-editcanvas-split" style={{ ['--b-canvas-side' as string]: `${prototypeMin.canvasSide}px` }}>{sheet}<div className="b-editcanvas-side">{side}</div></div> : sheet}
      {foot && <footer className="b-editcanvas-foot">{foot}</footer>}
    </section>
  }
  return <section className="b-slab-panel" data-surface="slab" data-stage={stage || undefined} aria-label={label ?? (typeof title === 'string' ? title : undefined)}>
    {(title || reading || hint || actions) && <header className="b-slab-panel-head">
      <div className="b-slab-panel-names">
        {title && (rename && typeof title === 'string' ? <NamedTitle title={title} rename={rename} /> : <h2 className="b-slab-panel-title">{title}</h2>)}
        {hint && <p className="b-slab-panel-hint">{hint}</p>}
      </div>
      {reading != null && reading !== false && <output className="b-slab-panel-reading" data-big={big || undefined}>{reading}</output>}
      {actions && <div className="b-slab-panel-actions">{actions}</div>}
    </header>}
    {/* UI-0.6.1: the body stands on the slab itself, in the slab's inks. A sheet around all of it was a box of the
        ground's colour in the middle of the slab. What is drawn or read at length (a curve, a waveform, a long text) is
        a `Sheet` the page puts in it (design.md §3.13 B). */}
    {children && <div className="b-slab-panel-body"><PenSurface value="slab">{children}</PenSurface></div>}
    {foot && <footer className="b-slab-panel-foot">{foot}</footer>}
  </section>
}

/** The slab standing in the middle of the page, `width` wide where it is measured (`at`, half the page's height unless
 *  the thing on it stands higher: the lab's trial is measured at its own middle, so at ±20° in a tall window its title
 *  stays clear of the edges): for a `SlabPanel` or a confirmation's stage in the middle. Page coordinates, as `useSlab`
 *  takes them. */
export function centredSlab(frame: SlabFrame, width = 560, at = frame.height / 2): SlabSpec {
  const half = Math.min(width, frame.width * 0.8) / 2
  return { l: Math.round(frame.width / 2 - half), r: Math.round(frame.width / 2 + half), at: Math.round(Math.min(at, frame.height / 2)) }
}

/** How wide a scene page's side column is. FIX-1207 ③: 290, so the scene (the page's subject) keeps the room. */
export const sceneSide = 290
/** Full screen: the options sheet is as wide as its content, never wider than this. */
export const sceneFullSide = 280
/** A scene's smallest width before the page stacks, and the width it wants before the side column gives way. */
export const sceneMin = 360, sceneWant = 480
/**
 * R3-03 (§3.13 A.5): where a `SceneLayout` page's slab edge stands: the scene (hard) from the left, the side column
 * (`sideWidth`, its narrowest row) on the right. Null: the page stacks.
 */
export function sceneSplit(sideWidth: number, frame: SlabFrame, k: number): Split | null {
  const stage = Math.min(frame.width, 1440), from = (frame.width - stage) / 2 + 16
  return splitAt({ from, to: from + stage - 32, band: Math.abs(k) * frame.height, rowsSide: 'after', rowsWant: sideWidth, hardWant: sceneWant, hardMin: sceneMin })
}
/**
 * Where a `SceneLayout` page puts the slab (`sceneSplit`): from the left, under the scene. Make it once per page (a slab
 * place is compared by identity).
 */
export const sceneSlab = (sideWidth: number = sceneSide): SlabPlace => (frame, lean) => {
  const split = sceneSplit(sideWidth, frame, lean.r)
  return split ? { l: null, r: split.at, at: frame.height / 2 } : restSlab(frame, lean.l)
}

/**
 * 场景页 (design.md §3.12). `scene(showing)`: the scene's frame; it is drawn twice while full screen (the page stays
 * under it), and only the one `showing` holds the scene. `reading` and `status`: what is read over the scene, at its top
 * left (a result in big figures, one line under it). `side`: the options, one column; it scrolls inside itself. The page puts the slab with `sceneSlab`.
 */
export function SceneLayout({ label, scene, reading, status, side, full, onClose, sideWidth = sceneSide, folded }: {
  label: string
  scene: (showing: boolean) => ReactNode
  reading?: ReactNode
  status?: ReactNode
  side: ReactNode
  full?: boolean
  onClose?: () => void
  sideWidth?: number
  /** ST-01 (STAGE 实验室「画布优先，配置可收起」): the side column is put away and the scene takes the whole stage. The page
   *  keeps the way back (its own button in `reading` / `status`, or the bar above) and puts the slab with `boardSlab()`
   *  while folded. Full screen is unchanged: there the options are a sheet over the scene. */
  folded?: boolean
}) {
  const geometry = useSlabGeometry()
  const split = folded ? undefined : geometry ? sceneSplit(sideWidth, geometry.frame, geometry.right.k) : undefined
  // FIX-1208 ①: full screen gives the scene the whole window. Its slab runs under everything and the options are one
  // sheet (片) at the right, only as wide as they need (at most `sceneFullSide`), not a column beside a leaning band.
  const fixed = { ['--b-scene-side' as string]: `fit-content(${Math.min(sideWidth, sceneFullSide)}px)`, ['--b-scene-gap' as string]: `${listDetailGutter}px` } as CSSProperties
  // SHAPE-02: the side column is straight, clear of the slab's edge by 留白 where the edge comes furthest in.
  const style = split ? { ['--b-scene-side' as string]: `${Math.round(split.rows)}px`, ['--b-scene-gap' as string]: `${Math.round(split.apart)}px` } as CSSProperties : fixed
  const over = (reading != null && reading !== false && reading !== '') || status
    ? <>{reading != null && reading !== false && reading !== '' && <output>{reading}</output>}{status && <p>{status}</p>}</> : null
  return <>
    <ScenePanes label={label} style={style} stacked={split === null} folded={folded} scene={scene(!full)} over={full ? null : over} side={side} />
    {full && <FullScreen scene label={label} onClose={onClose ?? (() => undefined)}>
      <ScenePanes full label={label} style={fixed} scene={scene(true)} over={over} side={side} />
    </FullScreen>}
  </>
}

/** The bottom bar (48, fixed to the window): a scene runs down to it. */
const sceneBelow = 48
function ScenePanes({ label, style, scene, over, side, full, stacked, folded }: { label: string; style: CSSProperties; scene: ReactNode; over: ReactNode; side: ReactNode; full?: boolean; stacked?: boolean; folded?: boolean }) {
  const box = useRef<HTMLDivElement>(null)
  usePaneHeight(true, box, sceneBelow)
  return <div ref={box} className="b-scene" data-layout="scene" data-full={full || undefined} data-stacked={stacked || undefined} data-folded={folded || undefined} style={style}>
    <section className="b-scene-stage" data-surface="slab" aria-label={label}>
      {scene}
      {over && <div className="b-scene-over">{over}</div>}
    </section>
    {!folded && <aside className="b-scene-side" data-pad-detail="" data-surface={full ? 'sheet' : undefined}>{side}</aside>}
  </div>
}

/**
 * 图 + 侧栏 (REFIT; the wheel): a figure the page places itself on the slab (it is laid by the window layout, design.md
 * §3.11, and stands outside the flow), and one column of rows beside it. `sideLeft`: how far the column starts from the
 * page's left; `minHeight`: the room the figure needs, so the page is at least that tall.
 */
export function FigureSide({ figure, side, sideLeft, sideWidth, minHeight }: { figure: ReactNode; side: ReactNode; sideLeft: number; sideWidth: number; minHeight?: number }) {
  // SHAPE-02 (§3.17): the column is straight; the window layout starts it clear of the slab's right edge.
  return <div className="b-figure-side" data-layout="figure-side" style={{ minHeight }}>
    {figure}
    <div className="b-figure-side-rows" data-pad-detail="" style={{ marginLeft: Math.max(0, sideLeft), maxWidth: sideWidth }}>{side}</div>
  </div>
}
