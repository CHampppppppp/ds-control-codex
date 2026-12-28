// R3-07: the theme sample (样张) wearing each of the seven presets, at the mock's size (600 wide), whatever the showcase
// itself wears. The row on top shows one preset larger, with its angle dragged, to watch the column follow the slab.
import { useState } from 'react'
import * as B from '../../blocks'
import { ThemeSample } from '../../blocks/themeScenes'
import { presets, type Theme } from '../../theme'
import { tables } from '../../i18n'

export function SampleDemo() {
  const [angle, setAngle] = useState<number | null>(null)
  const lean = (theme: Theme): Theme => angle === null ? theme : { ...theme, angle }
  return <div className="sc-sample-demo">
    <B.Slider label="样张的斜度" value={angle ?? 12} min={-20} max={20} live onCommit={setAngle} format={v => `${v}°`} />
    <div className="sc-sample-grid">
      {presets.map(preset => <div key={preset.id} className="sc-sample-cell" data-sc-sample={preset.id}>
        <ThemeSample theme={lean(preset.theme)} label={tables['zh-Hans'][preset.name]} />
        <small>{tables['zh-Hans'][preset.name]}</small>
      </div>)}
    </div>
  </div>
}
