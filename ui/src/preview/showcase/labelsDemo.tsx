// TASTE-210: key labels along the slab in the mock's page (1180 × 684). The left column points at a flat figure
// (`figurePoint`, parts as fractions of the figure's width); 「右摇杆」 points at a projected anchor that moves every frame,
// the way the 3D controller's parts will (TASTE-304).
import { useState } from 'react'
import * as B from '../../blocks'
import { PadKey } from '../../components/input-icons/KeyGlyph'
import { Fit } from './slabDemo'

/** The mock's figure: 520 wide at (330, 120) of the page. */
const figure = { left: 330, top: 120, width: 520 }
/** Parts of the mock (page pixels) as fractions of the figure's width. */
const part = (x: number, y: number, r: number) => ({ x: (x - figure.left) / figure.width, y: (y - figure.top) / figure.width, r: r / figure.width })
const at = (x: number, y: number, r: number) => B.figurePoint(figure, part(x, y, r))

function Page({ compact }: { compact: boolean }) {
  B.useSlab(B.mockSlabs.keys)
  // A stand-in for a projection: the stick's centre circling, as if the model turned.
  const [projected] = useState(() => () => { const a = performance.now() / 600; return { x: 650 + Math.cos(a) * 12, y: 284 + Math.sin(a) * 6, r: 31 } })
  return <>
    <svg className="sc-labels-figure" viewBox="0 0 1180 684" aria-hidden="true">
      <rect x={figure.left} y={figure.top} width={figure.width} height={figure.width * 0.66} />
    </svg>
    <B.KeyLabels label="键位" empty="未设置" compact={compact}
      left={[
        { id: 'l2', glyph: <PadKey id="l2" />, text: '减速光标', anchor: at(415, 141, 18) },
        { id: 'l1', glyph: <PadKey id="l1" />, text: '组合层', anchor: at(455, 151, 15) },
        { id: 'create', glyph: <PadKey id="create" />, text: '截屏', anchor: at(486, 170, 11) },
        { id: 'touchpad', glyph: <PadKey id="touchpad" />, text: '移动与点按', anchor: at(590, 193, 38) },
        { id: 'dpad', glyph: <PadKey id="up" />, text: '方向键', anchor: at(432, 213, 38) },
        { id: 'l3', glyph: <PadKey id="l3" />, anchor: at(530, 284, 21) },
      ]}
      right={[
        { id: 'r2', glyph: <PadKey id="r2" />, text: '加速光标', anchor: at(765, 141, 18) },
        { id: 'triangle', glyph: <PadKey id="triangle" />, text: '关闭标签页', anchor: at(748, 182, 17) },
        { id: 'circle', glyph: <PadKey id="circle" />, text: '鼠标右键', anchor: at(777, 213, 17) },
        { id: 'cross', glyph: <PadKey id="cross" />, text: '鼠标左键', anchor: at(748, 243, 17) },
        { id: 'square', glyph: <PadKey id="square" />, text: '一个很长很长的动作名，长到要在窗口边上截断', anchor: at(719, 213, 17) },
        { id: 'r3', glyph: <PadKey id="r3" />, text: '光标（立体投影）', anchor: projected },
      ]} />
  </>
}

export function LabelsDemo() {
  const [compact, setCompact] = useState(false)
  return <div className="sc-slab">
    <B.Switch label="矮窗口（行距 46）" checked={compact} onChange={setCompact} />
    <B.SlabProvider><Fit><B.Slab /><Page compact={compact} /></Fit></B.SlabProvider>
  </div>
}
