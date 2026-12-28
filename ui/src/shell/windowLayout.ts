// TASTE-404: design.md §3.11 窗口尺寸, as one pure function. Window width and page height plus the theme's lean in;
// positions and sizes out. Everything is continuous ("按比例，夹在上下限之间") except three things that come and go at a
// width or height (tab padding, the header's name, the page numeral).
// Page coordinates: x from the window's left, y from the top of the page area.
import type { Lean } from '../theme'
import { edgeX, type SlabFrame, type SlabSpec } from '../blocks/slabGeometry'
import { boardColumns, readingSplit, timetableSplit, type BoardColumns, type ReadingSplit } from '../blocks/prototypes'
import type { Split } from '../blocks/edgeRoom'

const clamp = (low: number, x: number, high: number) => Math.min(high, Math.max(low, x))

/** The narrowest window that shows the App's name in the top bar (design.md: 页眉名字). */
export const nameFrom = 1000

/** The bars around the page: 顶栏 76 and 底栏 48 (P = H − 124 in the design). */
export const BARS = { top: 76, bottom: 48 } as const
/** Page content is at most this wide, centred (the stage); bars and the slab run to the window's edges. */
export const STAGE_MAX = 1440

export interface WindowLayout {
  W: number; P: number
  /** 留边: from the window's edge to the bars' and the pager's ends. */
  g: number
  /** The stage: S wide, from X0. */
  S: number; X0: number
  /** Tabs pad 12 instead of 20 below 1100 wide; the header's name goes below 1000. */
  narrowTabs: boolean; hideName: boolean
  /** The page numeral's size; hidden when the page is shorter than 600. */
  numeral: number; showNumeral: boolean
  keys: { pitch: number; padW: number; padH: number; padLeft: number; padTop: number; slabW: number; labelRoom: number; layersTop: number; slab: SlabSpec }
  wheel: { D: number; left: number; top: number; slot: number; sideLeft: number; sideW: number; slab: SlabSpec }
  settings: { listLeft: number; listTop: number; listW: number; panelLeft: number; panelTop: number; panelW: number; art: number; slab: SlabSpec }
  drawer: { width: number; inset: number }
  /** ST-01 · STAGE 的页面原型（blocks/prototypes.ts）。Null：这一档窗口里这种原型上下叠。 */
  prototypes: { board: BoardColumns | null; reading: ReadingSplit | null; timetable: Split | null }
}

/**
 * The layout for a page area `W` × `P` (window width, page height) under `lean`. `slots` is the number of cells on the
 * wheel (the cell size follows it).
 */
export function windowLayout(W: number, P: number, lean: Pick<Lean, 'l' | 'r'>, slots = 8): WindowLayout {
  const frame: SlabFrame = { width: W, height: P }, edge = (spec: SlabSpec, side: 'l' | 'r', y: number) => edgeX(spec, side, y, lean, frame)
  const m = Math.max(Math.abs(lean.l), Math.abs(lean.r))
  const g = Math.round(clamp(24, W * 0.027, 48))
  const S = Math.min(W, STAGE_MAX), X0 = (W - S) / 2
  const numeral = Math.round(clamp(120, 0.28 * P, 240))

  // 键位（总览图）: the controller centred, the slab 80 wider, two columns of labels along its edges.
  const pitch = 8 * 52 <= P - 56 - 40 ? 52 : 46, span = 8 * pitch
  const padW = Math.round(clamp(300, Math.min(0.44 * S, 0.76 * P, W - 2 * (184 + 22 + g + m * span / 2) - 80), 640))
  const padH = padW * 0.66, padLeft = W / 2 - padW / 2, padTop = 56 + Math.max(0, P - 56 - (padH + 24 + 34)) * 0.3
  const slabW = padW + 80, keysSlab: SlabSpec = { l: W / 2 - slabW / 2, r: W / 2 + slabW / 2, at: padTop + padH / 2 }
  let labelRoom = Infinity
  for (const [side, count] of [['l', 7], ['r', 8]] as const) {
    const top = Math.max(64, keysSlab.at - (count * pitch - (pitch - 42)) / 2)
    for (let row = 0; row < count; row++) {
      // SHAPE-02: each side's labels are one straight column, 24 clear of the edge where it comes furthest in (keyLabels
      // `placeLabels`); the room is the narrowest row's.
      const y = top + row * pitch, ends = [edge(keysSlab, side, y), edge(keysSlab, side, y + 42)]
      const x = side === 'l' ? Math.min(...ends) - 24 : Math.max(...ends) + 24
      labelRoom = Math.min(labelRoom, Math.floor(side === 'l' ? x - g : W - g - x))
    }
  }

  // 装备栏（轮在左）: the wheel sized by the window; when the right column has less than 320 the wheel gives way, down to 384.
  const wheelLeft = X0 + g + 28
  let D = Math.round(clamp(384, Math.min(0.78 * P, 0.42 * S), 560))
  let wheel: { top: number; at: number; r: number; sideLeft: number; sideW: number }
  for (;;) {
    const top = Math.max(64, (P - D) / 2 - 8), at = top + D / 2, r = wheelLeft + D + 60
    // SHAPE-02 (§3.17): the column is straight, 24 clear of the slab's edge where the edge comes furthest in over the
    // page's height (the column runs from the top of the page as far down as its rows go): `reach` past the edge's x at
    // the wheel's middle. It keeps 320, or the wheel gives way.
    const reach = Math.abs(lean.r) * Math.max(at, P - at) + 24
    const sideLeft = r + reach, sideW = Math.min(560, W - X0 - g - 16 - sideLeft)
    wheel = { top, at, r, sideLeft, sideW }
    if (sideW >= 320 || D <= 384) break
    D = Math.max(384, D - Math.max(1, Math.ceil(320 - sideW)))
  }
  const slot = Math.round(clamp(56, 0.8 * 2 * Math.PI * 0.35 * D / slots, 92))

  // 设置（列表在左）: the list 0.45 of the stage within 400–560; the context panel at most 400, the list gives way below 300.
  const sat = 0.535 * P, listLeft = X0 + g + 16, listTop = 68, listBottom = Math.min(P - 16, listTop + 484)
  const panelTop = 96, panelBottom = Math.min(P - 16, panelTop + 340)
  let listW = Math.round(clamp(400, 0.45 * S, 560))
  let settings: { l: number; panelLeft: number; panelW: number }
  for (;;) {
    // SHAPE-02 (§3.17): the list is a straight column `listW` wide; the slab's edge stands 24 clear of it where the edge
    // comes furthest in over the list's height, so at the list's middle height it is that much further out.
    const l = listLeft + listW + 24 + Math.abs(lean.l) * Math.max(sat - listTop, listBottom - sat)
    const panelLeft = Math.max(l + lean.l * (sat - panelTop), l + lean.l * (sat - panelBottom)) + 56
    const panelW = Math.min(400, W - X0 - g - 12 - panelLeft)
    settings = { l, panelLeft, panelW }
    if (panelW >= 300 || listW <= 400) break
    listW = Math.max(400, listW - Math.max(1, Math.ceil(300 - panelW)))
  }

  // 编辑抽屉: half the window within 520–640, or what the slanted edge takes plus 320 of content, whichever is more.
  const inset = 72 + Math.abs(lean.l) * P / 2
  const drawer = Math.round(Math.max(clamp(520, 0.5 * W, 640), inset + 50 + 320 + g))

  return {
    W, P, g, S, X0, narrowTabs: W < 1100, hideName: W < nameFrom, numeral, showNumeral: P >= 600,
    keys: { pitch, padW, padH, padLeft, padTop, slabW, labelRoom, layersTop: padTop + padH + 24, slab: keysSlab },
    wheel: { D, left: wheelLeft, top: wheel.top, slot, sideLeft: wheel.sideLeft, sideW: wheel.sideW, slab: { l: null, r: wheel.r, at: wheel.at } },
    settings: { listLeft, listTop, listW, panelLeft: settings.panelLeft, panelTop, panelW: settings.panelW, art: settings.panelW >= 300 ? 168 : 120, slab: { l: settings.l, r: null, at: sat } },
    drawer: { width: drawer, inset: Math.round(inset + 50) },
    prototypes: { board: boardColumns(frame), reading: readingSplit(frame), timetable: timetableSplit(frame, lean.r) },
  }
}
