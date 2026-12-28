// TASTE-203: slices at every height of the scale, in each fill, and the one focus look on plain pieces.
// Walk onto the row of chips with the keyboard, or move the mouse over it: the same 光 slice follows.
import * as B from '../../blocks'

const heights = [['pager', '小分页 30'], ['callout', '键位标签 42'], ['tab', '页签 44'], ['option', '选项行 52']] as const
const fills = [['slab', '板面'], ['acid', '亮色'], ['alert', '警示']] as const

export function SliceDemo() {
  return <div className="sc-slices">
    {heights.map(([height, name]) => <div key={height} className="sc-slice-row" style={{ height: `var(--spacing-${height})` }}>
      {fills.map(([fill, label]) => <B.Slice key={fill} fill={fill}>{label} · {name}</B.Slice>)}
    </div>)}
    <div className="sc-slice-row sc-focus-row" role="group" aria-label="焦点">
      {['键位', '装备栏', '随手记', '设置'].map(name => <button key={name} type="button" className="sc-piece">{name}</button>)}
    </div>
  </div>
}
