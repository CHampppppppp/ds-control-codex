// R3-09: the popover (`Popover`) on 键位 › 手柄. Its width is its content's, at least 320px. 「手柄外观」 is `across`: a
// horizontal sheet cut at the theme's lean, round swatches with their names (`SwatchField named`; the chosen one has a
// glowing ring in 板, the one pointed at a glowing ring in 光). 「只有一行」 is the plain form. Click a head to open it.
import { useState } from 'react'
import * as B from '../../blocks'

const colors = [
  { id: 'white', name: '经典白', value: '#ffffff' }, { id: 'black', name: '午夜黑', value: '#34363d' }, { id: 'blue', name: '星光蓝', value: '#4f7fe0' },
  { id: 'red', name: '星辰红', value: '#d8433b' }, { id: 'pink', name: '新星粉', value: '#f08cb5' }, { id: 'purple', name: '银河紫', value: '#8a63d2' },
]

export function PopoverDemo() {
  const [shell, setShell] = useState('#ffffff'), [follow, setFollow] = useState(true), [only, setOnly] = useState(false)
  return <div className="sc-popover-row" style={{ position: 'relative' }}>
    <B.Popover across label="手柄外观" head="手柄外观">
      <B.SwatchField named label="手柄配色" colors={colors} value={shell} onCommit={next => setShell(next ?? '#ffffff')} />
      <B.Inline><span>跟随手柄姿态</span><B.Switch label="跟随手柄姿态" checked={follow} onChange={setFollow} /></B.Inline>
    </B.Popover>
    <B.Popover label="只有一行" head="只有一行">
      <B.Rows><B.Row title="开关"><B.Switch label="开关" checked={only} onChange={setOnly} /></B.Row></B.Rows>
    </B.Popover>
  </div>
}
