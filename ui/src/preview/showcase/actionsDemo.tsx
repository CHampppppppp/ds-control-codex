// R3-05: the action row at the bottom of an area that scrolls, on the ground and on the slab. Scroll either box: the
// row stays, and a shadow parts it from the content running under it.
import * as B from '../../blocks'

const none = () => undefined
const lines = Array.from({ length: 14 }, (_, i) => `第 ${i + 1} 行内容`)

function Box({ surface }: { surface?: 'slab' }) {
  return <div className="sc-actions-box" data-surface={surface}>
    <B.Rows>{lines.map(line => <B.Row key={line} title={line}><B.Hint>…</B.Hint></B.Row>)}</B.Rows>
    <B.ActionRow label="动作">
      <B.Button kind="primary" onClick={none}>保存</B.Button>
      <B.Button onClick={none}>试一次</B.Button>
      <B.Button onClick={none}>复制一套</B.Button>
      <B.DeleteButton label="删除" onClick={none} />
    </B.ActionRow>
  </div>
}

export function ActionsDemo() {
  return <div className="sc-actions"><Box /><Box surface="slab" /></div>
}
