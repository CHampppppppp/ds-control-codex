// 帮助层：一行给了 `help`，Options（键盘 O）或行尾的 ? 打开；示范用的是 510「双机」第一行的「这是什么？」。
import { useState } from 'react'
import * as B from '../../blocks'
import { handoffManual } from '../../components/HandoffPanel'
import { t } from '../../i18n'
import '../../settings/diagrams'

const handoff = handoffManual()
// What 701 has waiting for help, as one topic: the five ways a combo is pressed (each kind's name, then how).
const kinds: B.HelpTopic = { title: t('combos.kind.label'), paragraphs: [
  { name: t('combos.kind.seq.name'), text: t('combos.kind.seq.hint') },
  { name: t('combos.kind.chord.name'), text: t('combos.kind.chord.hint') },
  { name: t('combos.kind.hold.name'), text: t('combos.kind.hold.hint') },
  { name: t('combos.kind.double.name'), text: t('combos.kind.double.hint') },
  { name: t('combos.kind.touchpad.name'), text: t('combos.kind.touchpad.hint') },
] }

export function HelpDemo() {
  const [on, setOn] = useState(true)
  const [open, setOpen] = useState(false)
  return <div className="sc-slab">
    <B.Rows>
      <B.OpenRow title="重新连接" value="已连接「书房的 Mac」" help={handoff} onOpen={() => undefined} />
      <B.SwitchRow title="锁定时同时锁屏" checked={on} onChange={setOn} help={{ title: '锁定时同时锁屏', paragraphs: [{ text: '锁住手柄时，Mac 也锁屏。' }, { name: '解锁：', text: '用 Mac 自己的密码或触控 ID。' }] }} />
      <B.OpenRow title="有自己菜单的行" value="Options 里最后一项是帮助" help={handoff} options={[{ label: '重命名', onSelect: () => undefined }]} onOpen={() => undefined} />
    </B.Rows>
    <B.Rows><B.Row title="按法" help={kinds}><B.Button>普通的行：Options 或标题旁的 ?</B.Button></B.Row></B.Rows>
    <B.Card title="卡片" help={kinds}><B.Button>卡里任何地方按 Options</B.Button></B.Card>
    <B.HelpArea topic={kinds}><div className="sc-slab">一块区域（实验室的舞台）：右上角的 ?</div></B.HelpArea>
    <B.Button onClick={() => setOpen(true)}>直接打开帮助层</B.Button>
    {open && <B.HelpLayer topic={handoff} onClose={() => setOpen(false)} />}
  </div>
}
