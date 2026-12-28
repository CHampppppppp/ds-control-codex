import { isKeyPlan, type Catalog, type Config } from '../../contracts'
import { decodeOpenAction, decodeTextAction } from '../../bindings'
import { ShortcutLabel, SymbolLabel } from './InputLabel'
import { mouseSymbols } from './registry'
import { t } from '../../i18n'

// These are immutable native actions, not user macro defaults.
const fixedKeys: Record<string, { keyCodes: number[] }> = {
  return: { keyCodes: [36] }, shift_return: { keyCodes: [56, 36] }, backspace: { keyCodes: [51] }, tab: { keyCodes: [48] },
  space: { keyCodes: [49] }, shift_tab: { keyCodes: [56, 48] }, escape: { keyCodes: [53] }, cmd_tab: { keyCodes: [55, 48] },
  arrow_left: { keyCodes: [123] }, arrow_right: { keyCodes: [124] }, arrow_down: { keyCodes: [125] }, arrow_up: { keyCodes: [126] },
}
/** What an action is called, without its keys or text: a macro's own name, a built-in's label. */
export function actionLabel(action: string, catalog: Catalog): string {
  return decodeOpenAction(action) !== null ? t('action.kind.open.name') : action.startsWith('user:') ? action.slice(5) : action.startsWith('binding:') ? t('action.kind.chord.name')
    : decodeTextAction(action) !== null ? t('action.kind.type.name') : catalog.actions.find(item => item.id === action)?.label ?? (action === 'none' ? t('action.kind.none.name') : action)
}
/** The action's name, then (unless `brief`) its shortcut, typed text or target in quieter symbols. */
export function ActionSummary({ action, draft, catalog, id, brief }: { action: string; draft: Config; catalog: Catalog; id?: string; brief?: boolean }) {
  const text = decodeTextAction(action), opened = decodeOpenAction(action)
  const label = actionLabel(action, catalog)
  let detail
  if (brief) detail = null
  else if (opened !== null) detail = <span className="action-text">{opened}</span>
  else if (text !== null) detail = <span className="action-text">“{text}”</span>
  else if (action === 'dictation' || action === 'dictation_toggle') {
    const plan = draft.macros.dictation
    detail = <>{isKeyPlan(plan) && <ShortcutLabel plan={plan} />}<span>{action === 'dictation' ? t('action.summary.hold.status') : t('action.summary.toggle.status')}</span></>
  } else if (catalog.macroIDs.includes(action) || /^(user|binding):/.test(action)) {
    const plan = Object.hasOwn(draft.macros, action) ? draft.macros[action] : undefined
    detail = isKeyPlan(plan) ? <><ShortcutLabel plan={plan} />{plan.mode === 'hold' && <span> {t('action.summary.holding.status')}</span>}</> : plan ? <span>{t('macro.summary.steps.status', { count: plan.steps.length })}</span> : <span>{t('macro.summary.noKeys.status')}</span>
  } else if (action === 'slash' || action === 'at') {
    const typed = action === 'slash' ? draft.slashText : draft.atText
    detail = <span className="action-text">{typed === '' ? t('action.summary.empty.status') : `“${typed}”`}</span>
  } else if (Object.hasOwn(fixedKeys, action)) {
    detail = <ShortcutLabel plan={fixedKeys[action]} />
  }
  return <span id={id} className="action-summary">
    {Object.hasOwn(mouseSymbols, action) && action !== 'scroll'
      ? <SymbolLabel symbol={{ ...mouseSymbols[action], label }} /> : <span>{label}</span>}
    {detail && <><span aria-hidden="true"> · </span>{detail}</>}
  </span>
}
