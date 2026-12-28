import { useEffect, useState } from 'react'
import { selectionFromAction, validBindingText, type BindingSelection } from '../bindings'
import type { DSControlModel } from '../hooks/useDSControl'
import { ActionPicker, type PickerTarget } from './ActionPicker'
import { BindingFeelRows } from './BindingFeelRows'
import './binding-cards.css'
import { FieldError, Hint } from '../blocks'
import { t } from '../i18n'

/** Edits the action at `path` in Global or one app, and its feel (PROFILE-VIEW §18); an incomplete choice waits here until it is valid. */
export function MappingActionEditor({ model, path, app, action, target, holdAllowed, name }: {
  model: DSControlModel; path: string; app: string | null; action: string; target: PickerTarget; holdAllowed: boolean; name: string
}) {
  const config = model.fullDraft!
  const [pending, setPending] = useState<BindingSelection | null>(null)
  useEffect(() => setPending(null), [action])
  const value = pending ?? selectionFromAction(action, config)
  const update = (next: BindingSelection) => {
    if (next.category === 'keyboard' && !next.keyCodes.length ||
        next.category === 'builtin' && ['slash', 'at', 'custom_text'].includes(next.action) && !validBindingText(next.text)) {
      setPending(next)
      return
    }
    setPending(null)
    model.editBinding(path, app, next)
  }
  const message = model.field(path, app)
  return <div className="mapping-action-editor">
    <ActionPicker value={value} target={target} name={name} config={config} catalog={model.envelope!.catalog} holdAllowed={holdAllowed} onChange={update} />
    {pending && <Hint tone="warning">{pending.category === 'keyboard' ? t('binding.keys.missing.error') : t('binding.text.missing.error')}</Hint>}
    <BindingFeelRows model={model} place={path} app={app} action={action} name={name} />
    <FieldError>{message}</FieldError>
  </div>
}
