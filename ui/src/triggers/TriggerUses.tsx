// CFG-TRIGGER · 「用在哪」：每个扳机用途选一个效果（关 / 内置预设 / 效果库），和每个 App 平时的 L2 / R2 效果。
// Workshop 的扳机小页和设置页（手柄 › 扳机）用同一个组件。改了马上生效（规范 1.2），带「已生效 · 撤销」。
// 配置只在 Global（D5），选了哪个 App 的 Profile 都能直接改（维护人 2026-11-29）。
import { useEffect, useState } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { triggerUses, type RestingEffects, type TriggerEffectsBlock } from '../contracts/triggers'
import { Button, DeleteButton, FieldError, Inline, Moment, Row, Rows, Select } from '../blocks'
import { t } from '../i18n'
import { changeText } from '../settings/SettingRows'
import { useUndo } from '../pad/undo'
import { DS_CONTROL_PRESETS } from './dsControl'

/** 默认用的效果（Names.triggers），设置里没写的就是它。 */
export const defaultUse: Record<string, string> = {
  'safety-wall-left': 'confirm-wall', 'safety-wall-right': 'confirm-wall', 'press-confirm': 'confirm-wall',
  recording: 'recording-pulse', 'pad-section': 'pad-section-step', 'pad-drawer': 'pad-drawer-pull', 'wheel-approach': 'off', 'macro-layer': 'off',
}

export function effectsBlock(model: DSControlModel): TriggerEffectsBlock {
  return ((model.envelope?.config ?? model.draft)?.triggerEffects ?? {}) as TriggerEffectsBlock
}
function usesBlock(model: DSControlModel): Record<string, string> {
  return ((model.envelope?.config ?? model.draft)?.triggerUses ?? {}) as Record<string, string>
}
/** 一个用途现在用的效果名（旧写法 `safety-wall` 两边都算）。 */
export function usedEffect(model: DSControlModel, use: string): string {
  const uses = usesBlock(model)
  if (uses[use]) return uses[use]
  if (use.startsWith('safety-wall-') && uses['safety-wall']) return uses['safety-wall']
  return defaultUse[use] ?? 'off'
}

/** 下拉里的效果：关、内置预设（显示手感名）、效果库。A function, not a component: `Select` reads its `<option>` children. */
export function effectOptions(model: DSControlModel) {
  const library = effectsBlock(model).library ?? {}
  return <>
    <option value="off">{t('value.off.label')}</option>
    {DS_CONTROL_PRESETS.map((p) => <option key={p.name} value={p.name}>{p.feel}</option>)}
    {Object.entries(library).sort(([a], [b]) => a.localeCompare(b)).map(([name, entry]) =>
      <option key={name} value={name}>{t('trigger.option.library.label', { name: entry.label ?? name })}</option>)}
  </>
}
export const effectLabel = (model: DSControlModel, name: string | undefined) => {
  if (!name || name === 'off') return t('value.off.label')
  const entry = effectsBlock(model).library?.[name]
  return entry ? entry.label ?? name : DS_CONTROL_PRESETS.find((p) => p.name === name)?.feel ?? name
}
const useLabel = (name: string) => t.of('trigger.use', `${name}.label`)

export function TriggerUsesTable({ model, onChanged }: { model: DSControlModel; onChanged?: () => void }) {
  const offer = useUndo()
  const set = (use: string, label: string, before: string, next: string) => {
    if (before === next) return
    const write = (value: string) => {
      // The old one-wall key goes once a side is chosen on its own (both sides are written back as two).
      if (use.startsWith('safety-wall-') && usesBlock(model)['safety-wall']) {
        const other = use === 'safety-wall-left' ? 'safety-wall-right' : 'safety-wall-left'
        const uses = { ...usesBlock(model), [use]: value, [other]: usedEffect(model, other) }
        delete uses['safety-wall']
        return model.applyParameter('triggerUses', uses)
      }
      return model.applyParameter(`triggerUses.${use}`, value)
    }
    void write(next).then((ok) => { if (ok) onChanged?.() })
    offer(changeText(label, effectLabel(model, before), effectLabel(model, next)), () => void write(before))
  }
  return <Rows label={t('trigger.uses.title')}>
    {triggerUses.map((use) => {
      const value = usedEffect(model, use), label = useLabel(use)
      return <Row key={use} setting={`triggerUses.${use}`} title={label} error={model.field(`triggerUses.${use}`)}>
        <Select label={label} value={value} onValueChange={(next) => set(use, label, value, next)}>{effectOptions(model)}</Select>
      </Row>
    })}
  </Rows>
}

const inherit = '=inherit'
/**
 * 平时（没有别的扳机用途时）两个扳机的效果：Global 一行（PROFILE-VIEW §18），每个 App 一行。App 没设的一边沿用
 * Global，设成「关」就是关。
 */
export function TriggerAppsTable({ model, onChanged }: { model: DSControlModel; onChanged?: () => void }) {
  const offer = useUndo()
  const apps = effectsBlock(model).apps ?? {}, global = effectsBlock(model).global ?? {}, globalName = t('wheel.scope.global.name')
  const [adding, setAdding] = useState('')
  const listApplications = model.listApplications as DSControlModel['listApplications'] | undefined
  useEffect(() => { void listApplications?.() }, [listApplications])
  const installed = model.applications ?? []
  const name = (id: string) => installed.find((a) => a.id === id)?.name ?? id
  const write = (next: Record<string, RestingEffects>) => model.applyParameter('triggerEffects.apps', next).then((ok) => { if (ok) onChanged?.(); return ok })
  const change = (label: string, next: Record<string, RestingEffects>) => {
    const before = apps
    void write(next)
    offer(label, () => void write(before))
  }
  const shown = (value: string | undefined) => value === undefined ? t('binding.app.inherit.action') : effectLabel(model, value)
  const setSide = (id: string, side: 'l2' | 'r2', value: string) => {
    const entry = { ...apps[id] }
    const before = shown(entry[side])
    if (value === inherit) delete entry[side]; else entry[side] = value
    change(changeText(`${name(id)} ${side.toUpperCase()}`, before, shown(entry[side])), { ...apps, [id]: entry })
  }
  const writeGlobal = (next: RestingEffects) => model.applyParameter('triggerEffects.global', Object.keys(next).length ? next : undefined).then((ok) => { if (ok) onChanged?.(); return ok })
  const setGlobal = (side: 'l2' | 'r2', value: string) => {
    const before = global, next = { ...global }
    if (value === 'off') delete next[side]; else next[side] = value
    void writeGlobal(next)
    offer(changeText(`${globalName} ${side.toUpperCase()}`, effectLabel(model, global[side]), effectLabel(model, value)), () => void writeGlobal(before))
  }
  const remove = (id: string) => {
    const next = { ...apps }; delete next[id]
    change(t('trigger.apps.removed.status', { name: name(id) }), next)
  }
  const ids = Object.keys(apps).sort((a, b) => name(a).localeCompare(name(b)))
  return <div className="trigger-apps" aria-label={t('trigger.apps.title')}>
    <Rows>
      <Row title={globalName} setting="triggerEffects.global" error={model.field('triggerEffects.global')}>
        {(['l2', 'r2'] as const).map((side) => <Inline tight key={side}>{side.toUpperCase()}<Select label={`${globalName} ${side.toUpperCase()}`}
          value={global[side] ?? 'off'} onValueChange={(next) => setGlobal(side, next)}>{effectOptions(model)}</Select></Inline>)}
      </Row>
      {ids.map((id) => <Row key={id} title={<span title={id}>{name(id)}</span>}>
      {(['l2', 'r2'] as const).map((side) => <Inline tight key={side}>{side.toUpperCase()}<Select label={`${name(id)} ${side.toUpperCase()}`}
        value={apps[id][side] ?? inherit} onValueChange={(next) => setSide(id, side, next)}>
        <option value={inherit}>{t('binding.feel.global.name', { name: effectLabel(model, global[side]) })}</option>
        {effectOptions(model)}
      </Select></Inline>)}
      <DeleteButton of={name(id)} onClick={() => remove(id)} />
    </Row>)}
    </Rows>
    {/* TASTE-521: the empty list says what to do; the one action is the add row right under it, where it stays. */}
    {!ids.length && <Moment compact label={t('trigger.apps.empty.title')} title={t('trigger.apps.empty.title')} sentence={t('trigger.apps.empty.hint')} />}
    <Inline>
      <Select label={t('trigger.apps.add.label')} disabled={ids.length >= 64} value={adding} onValueChange={setAdding}>
        <option value="">{t('apps.choose.label')}</option>
        {installed.filter((a) => !apps[a.id]).map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
      </Select>
      <Button disabled={!adding} onClick={() => {
        change(t('trigger.apps.added.status', { name: name(adding) }), { ...apps, [adding]: {} }); setAdding('')
      }}>{t('action.add.action')}</Button>
    </Inline>
    <FieldError>{model.field('triggerEffects.apps')}</FieldError>
  </div>
}
