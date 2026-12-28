// TASTE-207: the footer as it looks on a page — keys only, a draft waiting, a change that just took effect, a reason.
// The real one is fixed to the window's bottom edge; here each sits in the page flow (`inline`).
import * as B from '../../blocks'
import { t } from '../../i18n'
import type { Hint } from '../../pad/controls'

const editing: Hint[] = [['lr', t('edit.select.action')], ['ud', t('trigger.keys.strength.hint')], ['confirm', t('edit.grab.action')], ['primary', t('edit.add.action')], ['back', t('edit.done.action')]]
const row: Hint[] = [['confirm', t('edit.grab.action')], ['back', t('edit.done.action')]]
const none = () => undefined

export function FooterDemo() {
  return <div className="sc-footers">
    <B.Footer inline hints={editing} />
    <B.Footer inline hints={row} draft={{ count: 2, primary: true, onApply: none }} />
    <B.Footer inline hints={row} undo={{ label: '锁定时同时锁屏 开 → 关', onUndo: none }} />
    <B.Footer inline hints={[]} note={{ text: t('pad.disabled.status'), tone: 'warn' }} draft={{ count: 12, onApply: none }} />
    <B.Footer inline hints={[]} idle={t('pad.start.hint')} />
  </div>
}
