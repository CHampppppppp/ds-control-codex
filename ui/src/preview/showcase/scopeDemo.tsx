// R3-02: theme scopes. A 晴空 window (whatever the showcase itself wears) with two areas in it, one wearing 光网 and one
// wearing 酸雨; the same real blocks in all three. Each one leans its own slab, draws its own texture, casts its own
// shadows and shows its own focus, and nothing of the outer one leaks in. The texture row above changes the window's own
// texture, to check that 全息 or 辉光 outside does not reach the areas inside.
import { useLayoutEffect, useRef, useState } from 'react'
import * as B from '../../blocks'
import { presetById, textures, type Texture, type Theme } from '../../theme'
import { ThemeScope } from '../../theme/ThemeScope'

const none = () => undefined
const textureNames: Record<Texture, string> = { flat: '平涂', holo: '全息', glow: '辉光' }
const preset = (id: string): Theme => presetById(id)!.theme

/** Where each scope's slab stands (rules, so they follow the box's size): through the middle of an area; behind the
 *  window's own column on the left. */
const band: B.SlabPlace = frame => ({ l: frame.width * 0.42, r: frame.width * 0.78, at: frame.height / 2 })
const windowBand: B.SlabPlace = frame => ({ l: frame.width * 0.2, r: frame.width * 0.31, at: frame.height / 2 })

/** The scope's slab, filling the box it is in. */
function Backdrop({ place = band }: { place?: B.SlabPlace }) {
  B.useSlab(place)
  return <B.Slab />
}

/** The same handful of blocks in every scope: buttons with the delete bin, rows, a field, a text area, a card. */
function Controls({ name }: { name: string }) {
  const box = useRef<HTMLDivElement>(null)
  // One slice focus (a button) and one frame focus (the text area), so the focus of each texture shows.
  useLayoutEffect(() => {
    const root = box.current
    if (!root) return
    const marks = [root.querySelector<HTMLElement>('.sc-scope-focus button'), root.querySelector<HTMLElement>('textarea')]
      .flatMap(element => element ? [B.markFocus(element)] : [])
    return () => marks.forEach(undo => undo())
  }, [])
  const [on, setOn] = useState(true)
  return <div ref={box} className="sc-scope-controls">
    <h3>{name}</h3>
    <B.Inline>
      <B.Button kind="primary" onClick={none}>保存</B.Button>
      <span className="sc-scope-focus"><B.Button onClick={none}>试一次</B.Button></span>
      <B.Button kind="danger" onClick={none}>删除</B.Button>
      <B.DeleteButton of="这一套" onClick={none} />
    </B.Inline>
    <B.Rows>
      <B.SwitchRow title="跟随系统" checked={on} onChange={setOn} />
      <B.Row title="名字"><B.TextField label="名字" value="雨夜" onCommit={none} /></B.Row>
    </B.Rows>
    <B.TextArea label="备注" value={'同一组积木\n穿另一套主题'} rows={3} onCommit={none} />
    <B.Card title="卡片" hint="影子和底色按这一块算">一张卡片</B.Card>
  </div>
}

export function ScopeDemo() {
  const [tex, setTex] = useState<Texture>('flat')
  const outer: Theme = { ...preset('clearSky'), tex }
  return <div className="sc-scope-demo">
    <B.Segmented label="窗口的质感" options={textures.map(value => ({ value, label: textureNames[value] }))} value={tex} onChange={setTex} />
    <ThemeScope theme={outer} className="sc-scope-window" data-sc-scope="clearSky">
      <Backdrop place={windowBand} />
      <div className="sc-scope-grid">
        <Controls name="晴空 · 窗口" />
        <ThemeScope theme={preset('grid')} className="sc-scope-area" data-sc-scope="grid"><Backdrop /><Controls name="光网" /></ThemeScope>
        <ThemeScope theme={preset('acidRain')} className="sc-scope-area" data-sc-scope="acidRain"><Backdrop /><Controls name="酸雨" /></ThemeScope>
      </div>
    </ThemeScope>
  </div>
}
