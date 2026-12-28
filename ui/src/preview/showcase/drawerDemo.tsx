// TASTE-209: the edit drawer with option rows, and a step deeper (a drawer inside it).
import { useState } from 'react'
import * as B from '../../blocks'

export function DrawerDemo() {
  const [open, setOpen] = useState(false)
  const [deeper, setDeeper] = useState(false)
  const [mode, setMode] = useState('tap')
  const [haptic, setHaptic] = useState(true)
  const [speed, setSpeed] = useState(40)
  return <div className="sc-slab">
    <B.Button onClick={() => setOpen(true)}>打开「叉键」的抽屉</B.Button>
    {open && <B.Drawer title="叉键" onClose={() => { setDeeper(false); setOpen(false) }}>
      <B.Rows>
        <B.ChoiceRow title="怎么按" value={mode} options={[{ value: 'tap', label: '单按' }, { value: 'hold', label: '按住' }, { value: 'long', label: '长按' }]} onChange={setMode} />
        <B.SwitchRow title="按下时震一下" checked={haptic} onChange={setHaptic} />
        <B.AmountRow title="连发速度" value={speed} min={0} max={100} unit="%" onCommit={next => setSpeed(next ?? 0)} />
        <B.OpenRow title="换一个动作" value="鼠标左键" onOpen={() => setDeeper(true)} />
        <B.OpenRow title="清掉这个键" tone="danger" onOpen={() => setOpen(false)} />
      </B.Rows>
      {deeper && <B.Drawer title="换一个动作" back="叉键" onClose={() => setDeeper(false)}>
        <B.Rows>
          <B.OpenRow title="鼠标左键" onOpen={() => setDeeper(false)} />
          <B.OpenRow title="鼠标右键" onOpen={() => setDeeper(false)} />
          <B.OpenRow title="回车" onOpen={() => setDeeper(false)} />
        </B.Rows>
      </B.Drawer>}
    </B.Drawer>}
  </div>
}
