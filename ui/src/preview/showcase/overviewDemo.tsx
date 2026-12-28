// TASTE-501: 总览图 in the mock's page (1180 × 684): a stand-in protagonist on the slab, labels on both edges pointing at
// it, and under them a switch that changes the whole picture (the keys page's three layers).
import { useState } from 'react'
import * as B from '../../blocks'
import { PadKey } from '../../components/input-icons/KeyGlyph'
import { Fit } from './slabDemo'

const figure = { left: 330, top: 120, width: 520 }
const at = (x: number, y: number, r: number) => B.figurePoint(figure, { x: (x - figure.left) / figure.width, y: (y - figure.top) / figure.width, r: r / figure.width })
const layers = { tap: '单按', l1: '按住 L1', hold: '长按' } as const
type Layer = keyof typeof layers
const texts: Record<Layer, Record<string, string | undefined>> = {
  tap: { l1: '切换窗口', up: '方向上', cross: '鼠标左键', circle: '鼠标右键' },
  l1: { l1: undefined, up: '中断', cross: '粘贴', circle: '剪切' },
  hold: { l1: undefined, up: undefined, cross: '复制', circle: undefined },
}

function Page() {
  B.useSlab(B.mockSlabs.keys)
  const [layer, setLayer] = useState<Layer>('tap')
  const [open, setOpen] = useState<string | null>(null)
  const label = (id: 'l1' | 'up' | 'cross' | 'circle', anchor: B.PointerEnd) => ({ id, glyph: <PadKey id={id} />, text: texts[layer][id], anchor })
  return <B.OverviewFigure label="键位" empty="未设置"
    figure={<svg className="sc-labels-figure" viewBox="0 0 1180 684" aria-hidden="true"><rect x={figure.left} y={figure.top} width={figure.width} height={figure.width * 0.66} /></svg>}
    left={[label('l1', at(455, 151, 15)), label('up', at(432, 200, 14))]}
    right={[label('circle', at(777, 213, 17)), label('cross', at(748, 243, 17))]}
    onOpen={setOpen}
    below={<>
      <B.Segmented label="按法" value={layer} onChange={setLayer} options={(Object.keys(layers) as Layer[]).map(id => ({ value: id, label: layers[id] }))} />
      {open && <B.Hint>打开了 {open} 的编辑抽屉</B.Hint>}
    </>} />
}

export function OverviewDemo() {
  return <div className="sc-slab"><B.SlabProvider><Fit><B.Slab /><Page /></Fit></B.SlabProvider></div>
}
