// TASTE-402 · 提醒中心: opened from the count in the top-right corner. 待处理 and 报错 first, each with what to do;
// then what is merely so (状态). UI-0.6.1: notices only. The configuration file, the diagnostics, the factory reset and the
// credits are in 设置 › 通用 › 维护; with nothing to say, the page is one line in its middle.
import { Button, Card, Moment, Row, Rows } from '../blocks'
import { openSettings } from '../settings/registry'
import type { DSControlModel } from '../hooks/useDSControl'
import { t, type TextKey } from '../i18n'
import type { NoticeGroup, NoticeItem } from './notices'
import './notices.css'

const groups: readonly [NoticeGroup, TextKey][] = [['todo', 'notices.todo.title'], ['error', 'notices.errors.title'], ['state', 'notices.state.title']]

export function NoticeCenter({ items, model }: { items: readonly NoticeItem[]; model: DSControlModel }) {
  const act = (item: NoticeItem) => {
    const action = item.action
    if (!action) return
    if (action.kind === 'grant' && action.permission) void model.openPermission(action.permission)
    else if (action.kind === 'enableDesktop') void model.enableDesktop()
    else if (action.kind === 'restartAudio') void model.restartAudio()
    else if (action.kind === 'refresh') void model.refresh()
    else if (action.kind === 'relaunch') void model.relaunch()
    else if (action.kind === 'maintenance') openSettings('general')
  }
  const shown = groups.filter(([group]) => items.some(item => item.group === group))
  return <div className="notice-center" data-empty={items.length === 0 || undefined} aria-label={t('notices.title')}>
    {!items.some(item => item.group !== 'state') && <Moment compact={items.length > 0} inline label={t('notices.empty.title')} title={t('notices.empty.title')} sentence={t('notices.empty.status')} />}   {/* TASTE-521 */}
    {shown.map(([group, title]) => <Card key={group} title={t(title)}>
      <Rows label={t(title)}>{items.filter(item => item.group === group).map(item =>
        <Row key={item.id} title={item.title} hint={item.detail}>
          {item.action && <Button disabled={model.busy && item.action.kind !== 'grant'} onClick={() => act(item)}>{item.action.label}</Button>}
        </Row>)}
      </Rows>
    </Card>)}
  </div>
}
