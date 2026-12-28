// ST-01 · STAGE 的四种页面原型，各在三档页面区里（最小、默认、最大，缩放后放进陈列页）。只用积木和它们的新参数；
// 演示数据是写死的几行字，故意有一行超长。斜度用陈列页顶上的滑杆或地址（#clearSky/-20）。
import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import * as B from '../../blocks'
import type { SlabFrame } from '../../blocks'

const none = () => undefined
const long = '这一条故意写得很长，用来看窄窗口里会不会压到板边、截断或者和旁边的一栏叠在一起'
export const frames: Record<string, SlabFrame> = { 最小: { width: 960, height: 516 }, 默认: { width: 1180, height: 656 }, 最大: { width: 1728, height: 956 } }

/** A page area `frame` big, scaled to the showcase's width: the slab and the layout measure it as the app's page area. */
function Sized({ frame, children }: { frame: SlabFrame; children: ReactNode }) {
  const outer = useRef<HTMLDivElement>(null)
  const [k, setK] = useState(1)
  useLayoutEffect(() => {
    const element = outer.current
    if (!element) return
    const measure = () => setK(Math.min(1, element.clientWidth / frame.width))
    measure()
    const watch = new ResizeObserver(measure); watch.observe(element)
    return () => watch.disconnect()
  }, [frame.width])
  return <div ref={outer} className="sc-fit" style={{ height: frame.height * k }}>
    <div className="sc-slab-page sc-proto-page" style={{ width: frame.width, height: frame.height, transform: `scale(${k})` }}>{children}</div>
  </div>
}

const board = B.boardSlab(), timetable = B.timetableSlab()
const labels = (side: string, count: number) => Array.from({ length: count }, (_, i) => ({ id: `${side}${i}`, text: i === 2 ? long : `动作 ${i + 1}`, glyph: <b>{side}{i + 1}</b> }))

function Board() {
  B.useSlab(board)
  return <B.OverviewFigure board label="键位" figure={<div className="sc-proto-figure" />} left={labels('L', 7)} right={labels('R', 8)} empty="未设置" onOpen={none}
    below={<B.Segmented label="层" options={[{ value: 'a', label: '单按' }, { value: 'b', label: '按住 L1' }, { value: 'c', label: '长按' }]} value="a" onChange={none} />} />
}
function Reading() {
  B.useSlab(B.noSlab)
  const [open, setOpen] = useState(0)
  return <B.ListDetail detailOn="paper"
    list={<>{['第一次握住手柄', '声音的远近', long, '关于触感'].map((title, i) => <B.OpenRow key={title} title={title} value="今天 14:28" current={i === open} onOpen={() => setOpen(i)} />)}</>}
    detail={<><h2>第一次握住手柄</h2><p>{long}{long}</p><p>{long}</p></>}
    detailFoot={<B.Inline spread><B.Button onClick={none}>播放</B.Button><B.Hint>00:12 / 00:40</B.Hint></B.Inline>} />
}
function Timetable() {
  B.useSlab(timetable)
  const [open, setOpen] = useState(0)
  return <B.ListDetail detailOn="slab" detailSide="start"
    list={<B.OptionGroup title="今天">{['15:30', '16:00', '17:30', '18:15', '23:00'].map((time, i) => <B.OpenRow key={time} title={time} value={i === 2 ? long : '每 2 小时'} current={i === open} onOpen={() => setOpen(i)} />)}</B.OptionGroup>}
    detail={<B.SlabPanel big reading="15:30" title="喝水" hint="今天 / 每 2 小时" foot={<B.ActionRow><B.Button onClick={none}>推迟</B.Button><B.Button kind="primary" onClick={none}>关闭规则</B.Button></B.ActionRow>} />} />
}
function Canvas() {
  B.useSlab(B.noSlab)
  return <B.SlabPanel canvas big title="喝水提醒" hint="录音 / 8.00 秒" reading="5.60"
    foot={<B.ActionRow spread><B.Button onClick={none}>重置选区</B.Button><B.Button kind="primary" onClick={none}>用于提醒</B.Button></B.ActionRow>}>
    <div className="sc-proto-canvas" />
  </B.SlabPanel>
}

const kinds: Record<string, () => ReactNode> = { 整幅展示: () => <Board />, 纸面阅读: () => <Reading />, 时间表: () => <Timetable />, 编辑画布: () => <Canvas /> }

/** `?proto=<名字>&bare=1`: that one alone over the whole window, at the window's own size, between a 76 bar and a 48 bar
 *  like the app's (the panes measure themselves against the window). */
function Bare({ render }: { render: () => ReactNode }) {
  return <div className="sc-proto-bare">
    <div className="sc-proto-bar" />
    <B.SlabProvider><div className="ds-stage sc-proto-area"><div className="ds-stage-slab" aria-hidden="true"><B.Slab /></div><div className="pad-page sc-proto-content">{render()}</div></div></B.SlabProvider>
    <div className="sc-proto-bar" data-bottom="" />
  </div>
}

/** `?proto=<名字>&size=<最小|默认|最大>` shows one; without them, all twelve (scaled: the panes' heights are only right with `bare`). */
export function PrototypesDemo() {
  const query = new URLSearchParams(location.search), only = query.get('proto'), size = query.get('size')
  if (only && query.get('bare') && kinds[only]) return <Bare render={kinds[only]} />
  return <div className="sc-moments">
    {Object.entries(kinds).filter(([name]) => !only || name === only).flatMap(([name, render]) =>
      Object.entries(frames).filter(([label]) => !size || label === size).map(([label, frame]) =>
        <figure key={`${name}-${label}`} className="sc-proto" data-proto={name} data-size={label}>
          <figcaption>{name} · {label} {frame.width}×{frame.height}</figcaption>
          <B.SlabProvider><Sized frame={frame}><B.Slab /><div className="pad-page sc-proto-content">{render()}</div></Sized></B.SlabProvider>
        </figure>))}
  </div>
}
