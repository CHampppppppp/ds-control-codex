// R3-04: the sheet (片) on the three surfaces that are not the page's ground: the slab, the bar, a drawer. On each: a
// one-line box, a search box, a many-line text and a curve on a `Sheet`. The boxes put themselves on a sheet; nothing here
// says so. Last, the same on the ground, where there is no sheet.
import { useState } from 'react'
import { Search } from 'lucide-react'
import * as B from '../../blocks'
import { Fit } from './slabDemo'

const none = () => undefined
const points = '0,110 60,90 120,40 180,52 240,24 300,30 360,70'

function Fields() {
  const [name, setName] = useState('喝水提醒')
  const [note, setNote] = useState('每隔一小时提醒一次。\n下午三点以后改成每隔两小时。\n周末不提醒。')
  return <div className="sc-sheet-stack">
    <B.TextField label="名字" value={name} onCommit={setName} />
    <B.TextField label="搜索" value="" placeholder="搜索提醒" icon={<Search size={15} />} live onCommit={none} />
    <B.TextArea label="说明" value={note} rows={3} onCommit={setNote} />
    <B.Sheet tight label="曲线">
      <svg className="sc-sheet-curve" viewBox="0 0 360 120" preserveAspectRatio="none" aria-hidden="true">
        <polygon points={`${points} 360,120 0,120`} /><polyline points={points} />
      </svg>
    </B.Sheet>
  </div>
}

function OnSlab() {
  B.useSlab(B.mockSlabs.settings)
  return <div className="sc-sheet-on-slab"><B.SlabPanel label="板上"><Fields /></B.SlabPanel></div>
}

export function SheetDemo() {
  const [open, setOpen] = useState(false)
  return <div className="sc-moments">
    <B.SlabProvider><Fit><B.Slab /><OnSlab /></Fit></B.SlabProvider>
    <div className="sc-sheet-row">
      <div className="sc-sheet-bar" data-surface="bar"><h3>底栏的颜色上</h3><Fields /></div>
      <div className="sc-sheet-ground"><h3>底上（不用片）</h3><Fields /></div>
    </div>
    <B.Inline><B.Button onClick={() => setOpen(true)}>打开抽屉</B.Button></B.Inline>
    {open && <B.Drawer title="抽屉上" onClose={() => setOpen(false)}><Fields /></B.Drawer>}
  </div>
}
