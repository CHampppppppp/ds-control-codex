// TASTE-205: a settings page as the mock draws it — option rows on the paper, the slab on the right, and on the slab the
// context panel for the row the focus is on. Walk the rows with ↑ ↓ (or click one): the panel follows without
// flashing. 「自定义」 has no diagram of its own and shows the generic one. TASTE-507: the rows in groups
// (`OptionGroup`), and a row that goes one layer in (`LayerRow`; ○ / Esc / 「‹ 光标与按键」 come back). R3-17: one rarely
// changed row (`RareRows`) is not folded; it comes last under 「不常用」.
import { useState } from 'react'
import * as B from '../../blocks'
import { Fit } from './slabDemo'

const items: Record<string, B.ContextItem> = {
  'demo.cursor': { diagram: 'stick', about: '右摇杆推到底时，光标每秒走多远。', default: '1600', range: '1–10000' },
  'demo.scroll': { diagram: 'scroll', about: '左摇杆推到底时，页面每秒滚多远。', default: '1400', range: '1–10000' },
  'demo.invert': { diagram: 'invert', about: '开启后，向上推是向下滚。', default: '关' },
  'demo.repeat': { diagram: 'repeat', about: '按住一个键，过多久开始连发。', default: '0.4 秒', range: '0.1–2 秒' },
  'demo.guard': { diagram: 'guard', about: '手柄离手时，Agent 自动停下。', default: '开' },
  'demo.custom': { about: '没有登记图解的项，用通用的图。', default: '无' },
  'demo.apps': { about: '每个 App 自己的光标速度。', meta: '1 项' },
}

function Page() {
  B.useSlab(B.mockSlabs.settings)
  const [cursor, setCursor] = useState(1600), [scroll, setScroll] = useState(1400), [invert, setInvert] = useState(false)
  const [repeat, setRepeat] = useState(0.4), [guard, setGuard] = useState(true), [custom, setCustom] = useState('none')
  return <div className="sc-context-rows"><B.SettingsColumn name="光标与按键" context={items}>
    <B.OptionGroup title="光标">
      <B.AmountRow title="光标速度" setting="demo.cursor" value={cursor} min={1} max={10000} step={100} onCommit={next => setCursor(next ?? 1600)} />
      <B.AmountRow title="滚动速度" setting="demo.scroll" value={scroll} min={1} max={10000} step={100} onCommit={next => setScroll(next ?? 1400)} />
      <B.LayerRow title="按 App 设置" setting="demo.apps" value="1 个 App">
        <B.ChoiceRow title="自定义" setting="demo.custom" options={[{ value: 'none', label: '无' }, { value: 'some', label: '有' }]} value={custom} onChange={setCustom} />
      </B.LayerRow>
      <B.RareRows count={1} pageRows={7}>
        <B.SwitchRow title="反转滚动" setting="demo.invert" checked={invert} onChange={setInvert} />
      </B.RareRows>
    </B.OptionGroup>
    <B.OptionGroup title="按键">
      <B.AmountRow title="重复等待" setting="demo.repeat" value={repeat} min={0.1} max={2} step={0.05} unit=" 秒" onCommit={next => setRepeat(next ?? 0.4)} />
    </B.OptionGroup>
    <B.OptionGroup title="安全">
      <B.SwitchRow title="手柄动态检测" setting="demo.guard" checked={guard} onChange={setGuard} />
    </B.OptionGroup>
  </B.SettingsColumn></div>
}

export function ContextDemo() {
  return <B.SlabProvider><Fit><B.Slab /><Page /></Fit></B.SlabProvider>
}
