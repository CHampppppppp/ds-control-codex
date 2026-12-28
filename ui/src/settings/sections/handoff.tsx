// 双机 tab (TASTE-510): one 「选项 + 情境」 page — pairing, the link, where the other Mac sits, and (under 「更多」) how far
// and how long the cursor must push past the shared edge.
import type { SettingsSection } from '../registry'
import { boardListSlab } from '../../blocks'
import { HandoffPanel } from '../../components/HandoffPanel'

export const section: SettingsSection = {
  id: 'handoff', tab: 'handoff', column: 'left', order: 10, page: true, slab: boardListSlab,
  render: model => <HandoffPanel model={model} />,
}
