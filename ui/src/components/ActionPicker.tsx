import { MacKeyboardPicker, allMacKeyboardCodes } from './MacKeyboardPicker'
import { keySymbol } from './input-icons'
import { Row, Rows, Segmented, Select, TextField } from '../blocks'
import { isKeyPlan, type Catalog, type Config, type Slot } from '../contracts'
import { selectionFromAction, type BindingCategory, type BindingSelection } from '../bindings'
import { t } from '../i18n'

const mouseActions = ['mouse_left', 'mouse_right', 'mouse_middle']
const builtinActions = ['handoff', 'dictation', 'dictation_toggle', 'memo_record', 'keyboard_toggle', 'aida_toggle', 'slash', 'at', 'custom_text', 'media_play', 'media_prev', 'media_next',
  'volume_up', 'volume_down', 'volume_mute', 'screenshot_full', 'screenshot_area']
const textActions = ['slash', 'at', 'custom_text']
/** Where the picker is used: a slot, or a trigger (which takes any action but dictation, and never holds). */
export type PickerTarget = Pick<Slot, 'allowedActions'>

function actionName(id: string, catalog: Catalog): string {
  if (id === 'custom_text') return t('action.custom.name')
  if (id.startsWith('user:')) return t('gesture.returnGuard.macro.name', { name: id.slice(5) })
  return catalog.actions.find(action => action.id === id)?.label ?? id
}

/** The first choice of a category: one the target allows. */
export function makeSelection(category: BindingCategory, target: PickerTarget, config: Config): BindingSelection {
  const allowed = (id: string) => target.allowedActions.includes(id)
  if (category === 'mouse') return selectionFromAction(mouseActions.find(allowed) ?? 'mouse_left', config)
  if (category === 'keyboard') return { category, action: 'binding', mode: 'tap', keyCodes: [], text: '' }
  if (category === 'builtin') return selectionFromAction(builtinActions.find(allowed) ?? 'slash', config)
  if (category === 'interface') return selectionFromAction(target.allowedActions.find(id => id.startsWith('pad_')) ?? 'none', config)
  return selectionFromAction('none', config)
}

export function selectionSummary(selection: BindingSelection, catalog: Catalog): string {
  if (selection.category === 'disabled') return t('action.kind.none.name')
  if (selection.category === 'keyboard') {
    const keys = selection.keyCodes.map(code => keySymbol(code).label).join(' + ') || t('action.keys.none.status')
    return selection.mode === 'hold' ? t('action.summary.holdKeys.status', { keys }) : t('action.summary.tapKeys.status', { keys })
  }
  if (selection.category === 'builtin' && textActions.includes(selection.action)) return t('action.summary.text.status', { text: selection.text || t('action.summary.noText.status') })
  return actionName(selection.action, catalog)
}

/** XP-104: keys written on the other system that this one has nothing for, not chosen again here yet. */
function elsewhere(value: BindingSelection, config: Config, catalog: Catalog): boolean {
  const plan = Object.hasOwn(config.macros, value.action) ? config.macros[value.action] : undefined
  const read = isKeyPlan(plan) ? plan.asRead?.codes : undefined
  return !!catalog.keysElsewhere?.includes(value.action) && !!read && read.length === value.keyCodes.length && read.every((code, index) => code === value.keyCodes[index])
}

/** Four categories, then the concrete action; the same picker for keys, L1 combos, triggers and every app row. */
export function ActionPicker({ value, target, name, config, catalog, holdAllowed = true, onChange }: {
  value: BindingSelection; target: PickerTarget; name: string; config: Config; catalog: Catalog; holdAllowed?: boolean
  onChange: (next: BindingSelection) => void
}) {
  const update = (changes: Partial<BindingSelection>) => onChange({ ...value, ...changes })
  // 界面键只在允许它们的格子上出现；摇杆格只有界面键和停用，别的类别不摆出来。
  const interfaceActions = target.allowedActions.filter(id => id.startsWith('pad_'))
  const onlyInterface = interfaceActions.length > 0 && target.allowedActions.every(id => id === 'none' || id.startsWith('pad_'))
  const categories = ([['interface', t('action.category.pad.name')], ['mouse', t('action.category.mouse.name')], ['keyboard', t('action.category.keyboard.name')], ['builtin', t('action.category.builtin.name')], ['disabled', t('action.category.none.name')]] as const)
    .filter(([category]) => category === 'interface' ? interfaceActions.length > 0 : category === 'disabled' || !onlyInterface)
  const builtins = [...builtinActions, ...Object.keys(config.macros).filter(id => id.startsWith('user:'))]
    .filter(id => id === 'custom_text' || id.startsWith('user:') || target.allowedActions.includes(id))
  const hold = value.mode === 'hold'
  return <div className="scene-action-picker">
    <Rows>
      <Row title={t('action.category.label')}>
        <Segmented label={t('action.category.of.label', { name })} value={value.category} onChange={category => onChange(makeSelection(category, target, config))}
          options={categories.map(([category, label]) => ({ value: category, label }))} />
      </Row>
      {value.category === 'mouse' && <Row title={t('action.mouse.label')}>
        <Select label={t('action.mouse.of.label', { name })} value={value.action} onValueChange={next => onChange(selectionFromAction(next, config))}>
          {mouseActions.map(action => <option key={action} value={action} disabled={!target.allowedActions.includes(action)}>{actionName(action, catalog)}</option>)}
        </Select>
      </Row>}
      {value.category === 'interface' && <Row title={t('action.category.pad.name')}>
        <Select label={t('action.pad.of.label', { name })} value={value.action} onValueChange={next => onChange(selectionFromAction(next, config))}>
          {interfaceActions.map(action => <option key={action} value={action}>{actionName(action, catalog)}</option>)}
        </Select>
      </Row>}
      {value.category === 'builtin' && <Row title={t('action.builtin.label')}>
        <Select label={t('action.builtin.of.label', { name })} value={value.action}
          onValueChange={action => onChange(action === 'custom_text' ? { ...value, action, text: '' } : selectionFromAction(action, config))}>
          {builtins.map(action => <option key={action} value={action}>{actionName(action, catalog)}</option>)}
        </Select>
      </Row>}
      {value.category === 'keyboard' && <>
        <Row title={t('action.trigger.label')} hint={holdAllowed ? undefined : t('action.release.hint')}>
          <Segmented label={t('action.trigger.of.label', { name })} value={value.mode}
            onChange={mode => update({ mode, keyCodes: mode === 'hold' ? [value.keyCodes.at(-1) ?? 49] : value.keyCodes })}
            options={(['tap', 'hold'] as const).map(mode => ({ value: mode, label: t.of('macro.mode', `${mode}.name`), disabled: mode === 'hold' && !holdAllowed }))} />
        </Row>
        <Row title={t(hold ? 'macro.keys.hold.label' : 'macro.keys.label')} hint={elsewhere(value, config, catalog) ? t('macro.keys.elsewhere.hint') : undefined}>
          <MacKeyboardPicker name={name} value={hold ? value.keyCodes[0] ?? null : null}
            values={value.keyCodes} allowedCodes={allMacKeyboardCodes} holdMode={hold} multiple={!hold}
            onChange={code => {
              const keyCodes = hold ? [code]
                : value.keyCodes.includes(code) ? value.keyCodes.filter(item => item !== code) : [...value.keyCodes, code]
              if (keyCodes.length > 0) update({ keyCodes })
            }} />
        </Row>
      </>}
      {value.category === 'builtin' && textActions.includes(value.action) && <Row title={t('action.text.label')}>
        <TextField live label={t('action.text.of.label', { name })} value={value.text} onCommit={text => update({ text })} placeholder={t('action.text.hint')} />
      </Row>}
    </Rows>
    <small className="scene-action-summary">{selectionSummary(value, catalog)}</small>
  </div>
}
