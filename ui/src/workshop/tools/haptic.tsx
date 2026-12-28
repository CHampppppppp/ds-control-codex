// CFG-HAPTIC · Workshop 「音圈」: the voice-coil cue editor (ui/src/haptics/HapticStudio.tsx). One file, as every tool.
import type { BridgeClient } from '../../bridge'
import { HapticStudio } from '../../haptics/HapticStudio'
import { noSlab } from '../../blocks'
import type { WorkshopTool } from '../registry'
import { t } from '../../i18n'

export const tool: WorkshopTool = {
  id: 'haptic', label: t('workshop.tool.haptic.name'), order: 20, slab: noSlab,
  render: context => <HapticStudio model={context.model} client={context.client as BridgeClient} intent={context.intent} emit={context.emit} done={context.done} changed={context.changed} />,
}
