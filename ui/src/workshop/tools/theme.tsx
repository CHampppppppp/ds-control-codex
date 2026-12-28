// R3-08 · Workshop 「主题」: the theme studio (ui/src/theme/ThemeWorkshop.tsx), last of the tools. One file, as every tool.
// FIX-1207 · 9: the page is one interactive sample, which draws its own slab (the window's is parked).
// FIX-1208 · 2: 设置 › 通用 opens it with `open: 'new'` for 「新的一套」 (a copy of the worn theme).
import type { WorkshopTool } from '../registry'
import { ThemeWorkshop } from '../../theme/ThemeWorkshop'
import { t } from '../../i18n'

export const tool: WorkshopTool = {
  id: 'theme', label: t('workshop.tool.theme.name'), order: 50, slab: null,
  render: context => <ThemeWorkshop model={context.model} emit={context.emit} fresh={context.intent?.open === 'new'} changed={context.changed} />,
}
