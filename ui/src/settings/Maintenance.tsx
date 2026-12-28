// UI-0.6.1 · 设置 › 通用 › 维护: looking after the App — the configuration file (read again, back to the defaults), the
// diagnostics, the factory reset and 关于. They stood in the notice center (TASTE-402, 516, 517), which is for notices only.
// What is long or serious is one layer in, so nothing here is red or runs until it is opened.
import { useState } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { LayerRow, OpenRow, OptionGroup, type ContextItem } from '../blocks'
import { Attribution } from '../components/Attribution'
import { DiagnosticsView } from '../components/DiagnosticsView'
import { FactoryResetCard } from '../reset/FactoryResetCard'
import { ResetDialog } from '../reset/ResetDialog'
import { t } from '../i18n'
import { about, layerItem } from './context'

/** The context panel's items of this group. */
export const maintenanceItems = (): Record<string, ContextItem> => ({
  'maintenance.guide': { about: about('maintenance.guide') },
  'maintenance.reload': { about: about('maintenance.reload') },
  'maintenance.defaults': { about: about('maintenance.defaults') },
  'maintenance.diagnostics': layerItem('maintenance.diagnostics'),
  'maintenance.factory': layerItem('maintenance.factory'),
  'maintenance.about': layerItem('maintenance.about'),
})

export function Maintenance({ model }: { model: DSControlModel }) {
  const [resetting, setResetting] = useState(false)
  return <OptionGroup title={t('settings.group.maintenance.title')}>
    <OpenRow setting="maintenance.guide" title={t('guide.title')} onOpen={() => void model.openGuide()} />
    <OpenRow setting="maintenance.reload" title={t('topbar.reload.action')} onOpen={() => void model.reread()} />
    <OpenRow setting="maintenance.defaults" title={t('topbar.defaults.more.action')} disabled={model.busy || !model.draft} onOpen={() => setResetting(true)} />
    <LayerRow setting="maintenance.diagnostics" title={t('diagnostics.title')}><DiagnosticsView model={model} /></LayerRow>
    <LayerRow setting="maintenance.factory" title={t('factoryReset.title')}><FactoryResetCard active={!!model.active} onDone={() => void model.reread()} /></LayerRow>
    <LayerRow setting="maintenance.about" title={t('about.title')}><Attribution /></LayerRow>
    {resetting && <ResetDialog dirty={model.dirty} onClose={() => setResetting(false)} onReset={blocks => { setResetting(false); void model.reset(blocks) }} />}
  </OptionGroup>
}
