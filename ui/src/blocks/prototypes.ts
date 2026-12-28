// ST-01 · STAGE 的四种页面原型。
// 纯函数：窗口（页面区）尺寸和斜度进，列宽和板的位置出。积木（OverviewFigure、ListDetail、SlabPanel、SceneLayout）读这里，
// 窗口尺寸（shell/windowLayout.ts）也读这里，所以最小宽度、让位和收起只在这一处定。页面不写这些数字。
//
//   整幅展示 board      键位：板铺满整个页面区，主角在中间，两侧是两列直的标签（OverviewFigure board）
//   纸面阅读 reading    随手记：没有板（noSlab），左边一列清单（约 28%），右边纸面上限行长的正文，底下钉一条（ListDetail detailOn="paper"）
//   时间表   timetable  提醒：选中的那一项在左边板上（约 44%），右边纸面上是按时间排的清单（ListDetail detailOn="slab" detailSide="start"）
//   编辑画布 canvas     工坊：没有板（noSlab）；题头和大读数在纸上，下面一块铺满舞台宽的直角画布，工具和动作排在它下面（SlabPanel canvas）
import { restSlab, SLAB_OVERHANG, type SlabFrame, type SlabSpec } from './slabGeometry'
import type { SlabPlace } from './Slab'
import { edgeGutter, splitAt, type Split } from './edgeRoom'
import './prototypes.css'

export type Prototype = 'board' | 'reading' | 'timetable' | 'canvas'
export const prototypes: readonly Prototype[] = ['board', 'reading', 'timetable', 'canvas']

/**
 * 最小宽度，全 App 只在这里（px，页面坐标）。比这还窄时积木自己改成上下叠（data-stacked），不缩字、不缩热区、不藏功能
 * （STAGE design.md §2「不可用缩小整个页面……解决溢出」）。
 */
export const prototypeMin = {
  /** 一列清单（随手记的记录、提醒的时间表之外的清单）。 */
  list: 240,
  /** 时间表那一列：时间、图标、名字、方式四样要并排放得下。 */
  timetable: 320,
  /** 板上的详情（选中的提醒、宏、方案）。和 layout.tsx 的 detailMin 是同一个数。 */
  detail: 320,
  /** 纸面阅读的正文列。 */
  reading: 360,
  /** 整幅展示两侧的一列标签（design.md §3.11「两侧标签至少留 184」）。 */
  boardColumn: 184,
  /** 编辑画布的画布高。 */
  canvasHeight: 160,
  /** ST-12: the column of numbers beside an edit canvas (`SlabPanel canvas side`). */
  canvasSide: 280,
} as const

/** 纸面阅读：正文一行最长多少（约 40 个 17px 的字）。宽窗口里正文不跟着拉长，多出来的是留白。 */
export const readingMeasure = 680
/** 清单占舞台的份额：纸面阅读约 28%（记录），时间表约 40%（一行只有名字、时间和开关，设置在板上，要宽的是板）。页面可以给自己的 `listShare`，限在这个范围里。 */
export const listShares = { reading: 0.28, timetable: 0.4 } as const
export const shareRange = { min: 0.2, max: 0.6 } as const
/** 整幅展示：一列标签最宽多少；份额是舞台的四分之一（STAGE design.md §4.1「左右各约四分之一用于固定键列」）。 */
export const boardColumnMax = 360, boardColumnShare = 0.25

const clamp = (low: number, x: number, high: number) => Math.min(high, Math.max(low, x))
/** 留边 g（design.md §3.11），和 keyLabels.pageMargin 同一个公式。 */
const margin = (width: number) => Math.round(clamp(24, width * 0.027, 48))

/** 舞台：最宽 1440，居中；`from` / `to` 是内容两头（各留 16），和 layout.tsx 的 listDetailSplit 一样量。 */
export function stageSpan(frame: SlabFrame): { from: number; to: number; width: number } {
  const stage = Math.min(frame.width, 1440), from = (frame.width - stage) / 2 + 16
  return { from, to: from + stage - 32, width: stage - 32 }
}

// ── 整幅展示 ────────────────────────────────────────────────────────────────

export interface BoardColumns {
  /** 一列标签的宽。 */
  width: number
  /** 左列的里端（标签右对齐到这里）和右列的里端（标签左对齐从这里起）。 */
  inner: { l: number; r: number }
  /** 两列中间留给主角的宽（两边各离标签一个留白）。 */
  figure: number
}
/**
 * 整幅展示的两列标签：各是舞台的四分之一减去留边，在 184 到 360 之间；两列都是直的，离窗口边 g。
 * 主角站在中间剩下的地方。Null：放不下两列 184 加中间 240（不会发生在 960 以上的窗口里，留给以后更窄的窗口）。
 */
export function boardColumns(frame: SlabFrame): BoardColumns | null {
  const stage = Math.min(frame.width, 1440), x0 = (frame.width - stage) / 2, g = margin(frame.width)
  const width = Math.round(clamp(prototypeMin.boardColumn, stage * boardColumnShare - g, boardColumnMax))
  const inner = { l: x0 + g + width, r: x0 + stage - g - width }
  const figure = inner.r - inner.l - 2 * edgeGutter
  return figure < prototypeMin.list ? null : { width, inner, figure }
}
/**
 * 整幅展示的板：两头都铺出页面（板的边不在屏幕上），所以斜度不切任何一列。`at`：主角的中心高（标签以它为中线竖排），
 * 默认页面区的正中。每页做一次（在 render 外面）：板的位置按身份比较。
 */
export const boardSlab = (at?: (frame: SlabFrame) => number): SlabPlace => frame => ({ l: null, r: null, at: at ? at(frame) : frame.height / 2 })
/** 一张板的两条边都不在屏幕上吗（整幅）。OverviewFigure board 用它查页面有没有放对板。 */
export const coversPage = (spec: Pick<SlabSpec, 'l' | 'r'>): boolean => spec.l === null && spec.r === null

// ── 纸面阅读 ────────────────────────────────────────────────────────────────

export interface ReadingSplit {
  /** 清单的宽。 */
  list: number
  /** 两列中间的空（没有板边，就是一个 48）。 */
  gap: number
  /** 正文列可用的宽（不超过 `readingMeasure` 的那一段才排字）。 */
  detail: number
}
/** 纸面阅读：清单是舞台的 `share`（240–400），正文要至少 360；放不下就上下叠（null）。 */
export function readingSplit(frame: SlabFrame, share: number = listShares.reading): ReadingSplit | null {
  const { width } = stageSpan(frame), gap = 48
  const list = Math.round(clamp(prototypeMin.list, width * share, 400))
  const detail = width - list - gap
  return detail < prototypeMin.reading ? null : { list, gap, detail }
}

// ── 时间表 ──────────────────────────────────────────────────────────────────

/**
 * 时间表：板在左边，托着选中的那一项（硬块，至少 320）；板的右边斜着，右边纸面上是时间表清单（至少 320）。
 * `share` 是清单的份额。两样中间站着：留白、板边扫过的那一段、留白（§3.13 A.5，splitAt）。Null：上下叠。
 * `rows` 是清单的宽，`hard` 是详情的宽，`at` 是板的右边在页面正中高度的 x。
 */
export function timetableSplit(frame: SlabFrame, k: number, share: number = listShares.timetable): Split | null {
  const { from, to } = stageSpan(frame)
  const total = to - from - 2 * edgeGutter - Math.abs(k) * frame.height
  return splitAt({ from, to, band: Math.abs(k) * frame.height, rowsSide: 'after', rowsWant: Math.round(total * share), rowsMin: prototypeMin.timetable,
    hardWant: Math.max(prototypeMin.detail, Math.round(total * (1 - share))), hardMin: prototypeMin.detail })
}
/** 时间表的板：从窗口左边铺过来，右边按 `timetableSplit` 解；上下叠时停到右边外面。每页做一次。 */
export const timetableSlab = (share: number = listShares.timetable): SlabPlace => (frame, lean) => {
  const split = timetableSplit(frame, lean.r, share)
  return split ? { l: null, r: split.at, at: frame.height / 2 } : restSlab(frame, lean.l)
}

// ── 不铺板（纸面阅读、编辑画布） ─────────────────────────────────────────────────

/**
 * 不铺板的页：板整个滑到页面右边外面，一点也不露（`useSlab(null)` 的停放位置会在右边露一条 30 宽的带，铺满舞台的正文和画布会压上去）。
 * 任何斜度下，板的左边在整页高度上都在页面右边外面。
 */
export const noSlab: SlabPlace = (frame, lean) => ({ l: frame.width + SLAB_OVERHANG + Math.abs(lean.l) * frame.height / 2, r: null, at: frame.height / 2 })

// ── 参数检查（「允许」和「拒绝」的用例在 prototypes.test.tsx） ─────────────────────

/** ListDetail 的参数：哪种原型，或者错在哪里。旧的用法（只给 listWidth，或 detailOn="slab"）还是旧的样子：undefined。 */
export function listDetailPrototype(props: { listWidth?: number; listShare?: number; detailOn?: 'slab' | 'paper'; detailSide?: 'end' | 'start' }): { prototype?: Prototype; problem?: string } {
  const { listWidth, listShare, detailOn, detailSide = 'end' } = props
  const where = '（docs/ui-rules.md §页面原型）'
  if (listShare !== undefined && listWidth !== undefined) return { problem: `ListDetail: listWidth 和 listShare 只给一个${where}` }
  if (listShare !== undefined && (!(listShare >= shareRange.min) || !(listShare <= shareRange.max))) return { problem: `ListDetail: listShare ${listShare} 不在 ${shareRange.min}–${shareRange.max}${where}` }
  if (listShare !== undefined && !detailOn) return { problem: `ListDetail: listShare 只给纸面阅读（detailOn="paper"）和板上的详情（detailOn="slab"）${where}` }
  if (detailSide === 'start' && detailOn !== 'slab') return { problem: `ListDetail: detailSide="start" 是时间表，详情要在板上（detailOn="slab"）${where}` }
  if (detailOn === 'paper' && listWidth !== undefined) return { problem: `ListDetail: 纸面阅读的清单按份额（listShare），不给 listWidth${where}` }
  if (detailSide === 'start' && listWidth !== undefined) return { problem: `ListDetail: 时间表的清单按份额（listShare），不给 listWidth${where}` }
  if (detailOn === 'paper') return { prototype: 'reading' }
  if (detailSide === 'start') return { prototype: 'timetable' }
  return {}
}

/** 积木的参数错了：测试里直接失败，开发版和预览里只报（一抛整页就白了，和 Segmented 一样）。 */
export function refuse(problem: string | undefined): void {
  if (!problem || !import.meta.env.DEV) return
  if (import.meta.env.MODE === 'test') throw new Error(problem)
  console.error(problem)
}
