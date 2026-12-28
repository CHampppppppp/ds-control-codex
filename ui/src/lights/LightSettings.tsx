// CFG-LIGHT · 设置 › 手柄 › 灯条：「用在哪」这一半——每个状态现在的灯（去 Workshop 改）、谁压过谁（优先级）、每个 App 的正常颜色。
// 改了马上生效，带「已生效 · 撤销」（规范 1.2）。灯只在 Global（选了 App 资料时只读）。
import { useEffect, useState } from 'react'
import { ArrowDown, ArrowUp, Pencil, RotateCcw } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { maxLightApps } from '../contracts/lights'
import { AddButton, Button, ColorField, DeleteButton, FieldError, Hint, IconButton, Inline, Moment, Row, Rows, Select } from '../blocks'
import { useUndo } from '../pad/undo'
import { useOpenWorkshop } from '../workshop/navigation'
import { effectLabels, labelOf, lightBlock, lookOf, priorityOf, sameLook, shownColor, stateDefaults } from './model'
import { t } from '../i18n'

/** 优先级从高到低：每个状态一行，色块是它现在的灯，「改」去 Workshop 的灯光小页，↑ ↓ 换位置。 */
export function LightStateList({ model }: { model: DSControlModel }) {
  const offer = useUndo()
  const openWorkshop = useOpenWorkshop()
  const order = priorityOf(model), defaults = stateDefaults(model)
  const shipped = defaults.map(s => s.name)
  const writeOrder = (next: string[]) => model.applyParameter('light.priority', next.join() === shipped.join() ? undefined : next)
  const move = (index: number, by: -1 | 1) => {
    const next = [...order], [item] = next.splice(index, 1)
    next.splice(index + by, 0, item)
    const before = order
    void writeOrder(next)
    offer(t(by < 0 ? 'light.states.movedUp.status' : 'light.states.movedDown.status', { name: labelOf(model, item) }), () => void writeOrder(before))
  }
  const reset = (name: string) => {
    const states = { ...(lightBlock(model).states ?? {}) }, before = lightBlock(model).states
    delete states[name]
    void model.applyParameter('light.states', states)
    offer(t('light.states.reset.status', { name: labelOf(model, name) }), () => void model.applyParameter('light.states', before))
  }
  if (!defaults.length) return null
  return <div className="light-states" aria-label={t('light.states.label')}>
    <Hint>{t('light.states.hint')}</Hint>
    <Rows>{order.map((name, index) => {
      const look = lookOf(model, name), factory = defaults.find(s => s.name === name)?.look
      const changed = !!look && !!factory && !sameLook(look, factory)
      const label = labelOf(model, name)
      return <Row key={name} setting={`light.states.${name}`}
        title={<span className="light-state"><span className="light-dot" style={{ background: look ? shownColor(model, name, look) : 'transparent' }} aria-hidden="true" /><span title={name}>{label}<small> {look ? (look.color === 'inherit' ? t('light.states.inheritColor.status') : '') + effectLabels[look.effect] : ''}{changed ? t('light.states.changed.status') : ''}</small></span></span>}>
        <IconButton label={t('list.moveUp.label', { name: label })} icon={<ArrowUp size={14} aria-hidden="true" />} disabled={index === 0} onClick={() => move(index, -1)} />
        <IconButton label={t('list.moveDown.label', { name: label })} icon={<ArrowDown size={14} aria-hidden="true" />} disabled={index === order.length - 1} onClick={() => move(index, 1)} />
        {openWorkshop && <Button icon={<Pencil size={14} aria-hidden="true" />} onClick={() => openWorkshop({ tool: 'light', open: name, purpose: t('light.states.workshop.hint', { name: label }) })}>{t('light.states.edit.action')}</Button>}
        <IconButton label={t('light.states.reset.label', { name: label })} icon={<RotateCcw size={14} aria-hidden="true" />} disabled={!changed} onClick={() => reset(name)} />
      </Row>
    })}</Rows>
    <FieldError>{model.field('light.priority')}</FieldError>
    <FieldError>{model.field('light.states')}</FieldError>
  </div>
}

/** 每个 App 在前台时自己的「正常」颜色（只换颜色，效果和别的状态照旧）。 */
export function LightAppColors({ model }: { model: DSControlModel }) {
  const offer = useUndo()
  const apps = lightBlock(model).apps ?? {}
  const [adding, setAdding] = useState('')
  const listApplications = model.listApplications as DSControlModel['listApplications'] | undefined
  useEffect(() => { void listApplications?.() }, [listApplications])
  const installed = model.applications ?? []
  const name = (id: string) => installed.find(a => a.id === id)?.name ?? id
  const normal = lookOf(model, 'normal')
  const change = (label: string, next: Record<string, { normal: string }>) => {
    const before = apps
    void model.applyParameter('light.apps', next)
    offer(label, () => void model.applyParameter('light.apps', before))
  }
  const remove = (id: string) => { const next = { ...apps }; delete next[id]; change(t('light.apps.removed.status', { name: name(id) }), next) }
  const ids = Object.keys(apps).sort((a, b) => name(a).localeCompare(name(b)))
  return <div className="light-apps" aria-label={t('light.apps.title')}>
    <Rows>{ids.map(id => <Row key={id} title={<span title={id}>{name(id)}</span>}>
      <ColorField label={t('light.apps.color.label', { name: name(id) })} value={apps[id].normal}
        onCommit={color => change(t('light.apps.changed.status', { name: name(id), color }), { ...apps, [id]: { normal: color } })} />
      <DeleteButton label={t('light.apps.remove.label', { name: name(id) })} onClick={() => remove(id)} />
    </Row>)}</Rows>
    {/* TASTE-521: the empty list says what to do; the one action is the add row right under it, where it stays. */}
    {!ids.length && <Moment compact label={t('light.apps.empty.title')} title={t('light.apps.empty.title')} sentence={t('light.apps.empty.hint')} />}
    <Inline>
      <Select label={t('light.apps.add.label')} disabled={ids.length >= maxLightApps} value={adding} onValueChange={setAdding}>
        <option value="">{t('apps.choose.label')}</option>
        {installed.filter(a => !apps[a.id]).map(a => <option key={a.id} value={a.id}>{a.name}</option>)}
      </Select>
      <AddButton disabled={!adding} onClick={() => {
        const start = normal && normal.color !== 'inherit' ? normal.color : '#004dff'
        change(t('light.apps.added.status', { name: name(adding) }), { ...apps, [adding]: { normal: start } }); setAdding('')
      }}>{t('light.apps.add.action')}</AddButton>
    </Inline>
    <FieldError>{model.field('light.apps')}</FieldError>
  </div>
}
