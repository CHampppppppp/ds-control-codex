// Design 4.2 (2026-11-19): DS Control holds the controller everywhere except while a game is in front.
import { useEffect, useState } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { AddButton, DeleteButton, Inline, Row, Rows, Select } from '../blocks'
import { t } from '../i18n'
import { InstalledAppPicker } from './InstalledAppPicker'
import './binding-cards.css'

/** The Apps that get the controller while they are in front, and 「添加 App」. TASTE-507: a layer of 设置 › 手柄 (no card). */
export function HandBackList({ model }: { model: DSControlModel }) {
  const [picking, setPicking] = useState(false)
  const listed = Object.keys(model.fullDraft?.handBack ?? {}).length > 0
  useEffect(() => { if (listed && !model.applications.length) void model.listApplications(false) }, [listed]) // eslint-disable-line react-hooks/exhaustive-deps
  const config = model.fullDraft
  if (!config) return null
  const list = config.handBack ?? {}
  const name = (id: string) => model.applications.find(app => app.id === id)?.name ?? id
  const set = (next: Record<string, boolean>) => model.edit('handBack', next)
  return <>
    <Rows>{Object.keys(list).sort().map(id => <Row key={id} title={name(id)}>
      <Select label={t('handback.front.label', { name: name(id) })} value={list[id] ? 'give' : 'keep'} onValueChange={next => set({ ...list, [id]: next === 'give' })}>
        <option value="give">{t('handback.give.name')}</option><option value="keep">{t('handback.keep.name')}</option>
      </Select>
      <DeleteButton label={t('handback.remove.label', { name: name(id) })} onClick={() => { const next = { ...list }; delete next[id]; set(next) }} />
    </Row>)}</Rows>
    {picking && <InstalledAppPicker model={model} title={t('handback.picker.title')} used={Object.keys(list)}
      onPick={id => { set({ ...list, [id]: true }); setPicking(false) }} onClose={() => setPicking(false)} />}
    <Inline><AddButton onClick={() => setPicking(true)}>{t('handback.add.action')}</AddButton></Inline>
  </>
}
