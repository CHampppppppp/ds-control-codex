// R3-06: the four controls in the theme's colours, on the three surfaces (底, 板, 底栏): a switch off and on, both again
// under the focus slice, a slider, a small chart drawn with the surface's pens, and a box to select text in.
import { useState } from 'react'
import * as B from '../../blocks'
import { usePens, type Surface } from '../../theme/pens'

const points = [[0, 70], [40, 52], [80, 20], [120, 30], [160, 12], [200, 16], [240, 44]] as const

function Chart({ on }: { on: Surface }) {
  const pen = usePens(on)
  const line = points.map(p => p.join(',')).join(' ')
  return <svg className="sc-ctl-chart" viewBox="0 0 240 80" aria-hidden="true">
    <rect width="240" height="80" fill={pen.ground} />
    <polygon points={`${line} 240,80 0,80`} fill={pen.area} />
    <polyline points={line} fill="none" stroke={pen.line} strokeWidth={pen.width.line} />
    <circle cx="80" cy="20" r={pen.radius.picked} fill={pen.hot} stroke={pen.text} strokeWidth="1.5" />
  </svg>
}

function Column({ title, on, surface }: { title: string; on: Surface; surface?: 'slab' | 'bar' }) {
  const [a, setA] = useState(false), [b, setB] = useState(true), [level, setLevel] = useState(40)
  return <div className="sc-ctl-col" data-surface={surface}>
    <h3>{title}</h3>
    <div className="sc-ctl-line"><B.Switch label="关" checked={a} onChange={setA} /><B.Switch label="开" checked={b} onChange={setB} /></div>
    <div className="sc-ctl-line"><span className="sc-ctl-focus" data-pad-focus=""><B.Switch label="焦点上 关" checked={false} onChange={() => undefined} /></span>
      <span className="sc-ctl-focus" data-pad-focus=""><B.Switch label="焦点上 开" checked onChange={() => undefined} /></span></div>
    <B.Slider label="强度" value={level} min={0} max={100} unit="%" onCommit={setLevel} live />
    <Chart on={on} />
    {/* The page cannot be selected (a game menu); text can, in a box. Click into it and select to see the colours. */}
    <B.TextField label="选区" value="选中一段文字的样子" onCommit={() => undefined} />
  </div>
}

export function ControlsDemo() {
  return <div className="sc-ctl">
    <Column title="底色" on="paper" />
    <Column title="板面" on="slab" surface="slab" />
    <Column title="底栏" on="bar" surface="bar" />
  </div>
}
