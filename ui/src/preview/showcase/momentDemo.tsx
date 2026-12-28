// TASTE-208: the moment, in the page flow — the second of the three warnings before the stillness guard goes off (警,
// the physical confirmation mid-hold, the fuse two-thirds burnt), and a plain one on the paper (an empty state).
// TASTE-521: and the compact one, an empty list inside a card.
import * as B from '../../blocks'
import { t } from '../../i18n'
import type { PhysicalConfirmState } from '../../contracts/physical-confirm'

const holding: PhysicalConfirmState = {
  active: true, prompt: 'agent.guardOff.confirm.prompt', targets: { left: 315, right: 90 },
  sticks: { left: { x: -0.55, y: 0.6 }, right: { x: 0.3, y: 0.05 } }, triggers: { l2: 0.52, r2: 0.2 },
  inRange: { left: true, right: false, l2: true, r2: false }, progress: 0.35, remaining: 6.4, timeout: 18,
  gesture: { magnitude: 0.8, tolerance: 20, band: [0.3, 0.7] },
}
const none = () => undefined

export function MomentDemo() {
  return <div className="sc-moments">
    <B.Moment inline tone="danger" label={t('agent.guardOff.title')}
      step={{ label: t('agent.guardOff.step.label', { step: 2, total: 3 }), step: 2, total: 3 }}
      title={t('agent.guardWarning.stop.title')} sentence={t('agent.guardWarning.stop.reason')} note={t('agent.guardOff.void.hint')}>
      <B.PhysicalConfirmPad state={holding} onCancel={none} countdown title={t('agent.guardOff.confirm.prompt')} />
    </B.Moment>
    <B.Moment inline label="随手记" title="还没有笔记" sentence="按住 L1 说一句，就记下来了。">
      <B.Button kind="primary" onClick={none}>开始录音</B.Button>
    </B.Moment>
    <B.Card title={t('trash.title')}>
      <B.Moment compact label={t('trash.empty.title')} title={t('trash.empty.title')} sentence={t('trash.empty.hint')} />
    </B.Card>
  </div>
}
